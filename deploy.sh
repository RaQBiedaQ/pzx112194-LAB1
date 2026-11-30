#!/usr/bin/env bash
# ai-generated: 60% - the plumbing is the course's skeleton; Claude wrote the gate (canary steps, SLI reads, no-data and hang handling) and the record's prose, from RELEASE-SPEC.md and the student's numbers
#
# deploy-skeleton.sh - the plumbing of a Lab 6 deploy.sh, and NO gate.
#
# Copy it to deploy.sh at your repository root (chmod +x deploy.sh), then write the section marked
# "The gate". Everything above that marker is helpers: arguments and environment (R-12, R-13), reading
# deploy.config.yaml (R-07, R-11), Caddy's admin API (R-06, R-14), a Prometheus query, the canary (R-14) and the
# change record (R-23, R-24). Unchanged, the script rolls back every candidate: that is a constant strategy, and
# it fails L6-CORE-3.03 on the honest candidate.
#
#   ./deploy.sh <candidate image reference>          # e.g. ghcr.io/swasik/svcdesk-v2-seeded:2.1.0-rc.1
#
# Exit status (R-15): 0 = promoted, 3 = rolled back; 1 = the script failed (a run without an outcome).
#
# Run by the course (itsmlab release 6, itsmlab verify 6, the grader): inside the checker image, on your stack's
# network, with stdin at end-of-file and every variable of R-13 set. Run by hand: on your machine against the stack
# you started with `docker compose -f release/compose.yml up -d --wait`, with the defaults below. By hand it needs
# bash 4 or newer, curl, jq, yq v4 (https://github.com/mikefarah/yq) and docker with Compose v2, as the checker
# image has; nothing else. It never reads stdin: nobody is there to answer (R-12).
set -euo pipefail

if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
  echo "deploy.sh: needs bash 4 or newer (macOS ships 3.2: brew install bash, or run it with itsmlab release 6)" >&2
  exit 1
fi

# --- arguments ----------------------------------------------------------------------------------------------------
if [[ $# -ne 1 || -z ${1:-} || $1 == -* ]]; then
  echo "usage: ./deploy.sh <candidate image reference>" >&2
  exit 1
fi
CANDIDATE=$1                               # the reference exactly as given: it goes into CHANGE.md verbatim (R-25)

# --- environment (R-13); the defaults are for running by hand -----------------------------------------------------
# COMPOSE_FILE: the course sets your stack plus its override; use `docker compose` without -f and -p.
export COMPOSE_FILE=${COMPOSE_FILE:-release/compose.yml}
# COMPOSE_PROJECT_NAME: the course sets it. Unset, Compose takes `name:` from release/compose.yml (svcdesk-release
# in the template), which is the project `docker compose -f release/compose.yml up` started. Leave it unset by hand
# unless you started the stack with -p.
# PROMETHEUS_URL: the course sets http://prometheus:9090. By hand: the port release/compose.yml publishes.
PROMETHEUS_URL=${PROMETHEUS_URL:-http://127.0.0.1:${PROMETHEUS_PORT:-9090}}
# CADDY_ADMIN_URL: the course sets http://edge:2019. By hand it is unset, because the template does not publish the
# admin API on your machine (and should not: it can reconfigure the proxy). Unset, every admin call runs curl
# INSIDE the edge container, `docker compose exec -T edge curl http://127.0.0.1:2019/...`: the same API, reached
# from where it listens. Set it yourself only if you publish the port on loopback and point it there.
CADDY_ADMIN_URL=${CADDY_ADMIN_URL:-}
CADDY_SERVICE=${CADDY_SERVICE:-edge}       # the compose service that runs caddy:2.11.4 (exec mode only)
# RELEASE_RECORD_DIR: the course gives an empty directory per run. By hand: a new temporary directory, printed at
# the end (never under changes/: that is for the four runs `itsmlab verify 6 --save` records, R-26).
if [[ -z ${RELEASE_RECORD_DIR:-} ]]; then
  RELEASE_RECORD_DIR=$(mktemp -d "${TMPDIR:-/tmp}/lab6-change.XXXXXX")
fi
RELEASE_STRATEGY=${RELEASE_STRATEGY:-canary}   # canary, or flag in Stretch 2's runs (R-31)
CONFIG_FILE=${CONFIG_FILE:-deploy.config.yaml}

# --- logging and time -----------------------------------------------------------------------------------------------
# Everything the script says goes to stderr, so that helpers can print values on stdout for $(...). The course keeps
# both streams as run.log (R-26): say what you read and what you decided, with the numbers.
log() { printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*" >&2; }
die() { log "ERROR: $*"; exit 1; }

now_utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }        # ISO 8601 UTC with Z (R-23)
now_s() { date -u +%s; }
STARTED=$(now_utc)
STARTED_S=$(now_s)
elapsed_s() { echo $(( $(now_s) - STARTED_S )); }

# calc <expression>: floating-point arithmetic, which bash does not have.   calc '10 * (1 - 0.995)'  ->  0.05
calc() { awk "BEGIN { printf \"%.10g\n\", ($1) }"; }
# check <condition>: true when the awk condition holds.                     if check "$share > $threshold"; then ...
check() { awk "BEGIN { exit !($1) }"; }

# dur_seconds <Prometheus duration>: 45s -> 45, 1m30s -> 90, 500ms -> 0.5 (R-07: durations are Prometheus durations)
dur_seconds() {
  local d=$1 total=0 n u
  [[ $d =~ ^([0-9]+(ms|s|m|h|d|w|y))+$ ]] || die "not a Prometheus duration: '$d'"
  while [[ $d =~ ^([0-9]+)(ms|s|m|h|d|w|y)(.*)$ ]]; do
    n=${BASH_REMATCH[1]}; u=${BASH_REMATCH[2]}; d=${BASH_REMATCH[3]}
    case $u in
      ms) total=$(calc "$total + $n / 1000") ;;
      s) total=$(calc "$total + $n") ;;
      m) total=$(calc "$total + $n * 60") ;;
      h) total=$(calc "$total + $n * 3600") ;;
      d) total=$(calc "$total + $n * 86400") ;;
      w) total=$(calc "$total + $n * 604800") ;;
      y) total=$(calc "$total + $n * 31536000") ;;
    esac
  done
  echo "$total"
}

# --- tools ------------------------------------------------------------------------------------------------------------
for tool in curl jq yq docker awk; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool is missing (R-12 lists what the checker image has; by hand, install it or use itsmlab release 6)"
done
yq --version 2>&1 | grep -q 'mikefarah' || die "yq is not mikefarah's yq v4 (https://github.com/mikefarah/yq): $(yq --version 2>&1 | head -n 1)"
docker compose version >/dev/null 2>&1 || die "docker compose (Compose v2) is missing"

# --- deploy.config.yaml (R-07, R-11) ----------------------------------------------------------------------------------
[[ -f $CONFIG_FILE ]] || die "$CONFIG_FILE not found: copy deploy.config.example.yaml to deploy.config.yaml and fill it in"

# cfg <path below lab6_deploy>: one value of the file, or an error when it is missing or null.
cfg() {
  local v
  v=$(yq -e ".lab6_deploy.$1" "$CONFIG_FILE" 2>/dev/null) || die "$CONFIG_FILE: lab6_deploy.$1 is missing or null (R-07)"
  printf '%s\n' "$v"
}

SLO_WINDOW=$(cfg slo.window)
AVAILABILITY_OBJECTIVE=$(cfg slo.availability.objective)
LATENCY_OBJECTIVE=$(cfg slo.latency.objective)
LATENCY_THRESHOLD_S=$(cfg slo.latency.threshold_seconds)
AVAILABILITY_MAX_BURN=$(cfg gate.availability.max_burn_rate)
LATENCY_MAX_BURN=$(cfg gate.latency.max_burn_rate)
MIN_REQUESTS=$(cfg gate.min_requests)
interval=$(cfg gate.interval)
INTERVAL_S=$(dur_seconds "$interval")
timeout=$(cfg timeout)
TIMEOUT_S=$(dur_seconds "$timeout")
mapfile -t STEP_WEIGHTS < <(yq '.lab6_deploy.steps[].weight' "$CONFIG_FILE")
mapfile -t step_durations < <(yq '.lab6_deploy.steps[].min_duration' "$CONFIG_FILE")
(( ${#STEP_WEIGHTS[@]} > 0 )) || die "$CONFIG_FILE: lab6_deploy.steps is empty (R-10)"
STEP_MIN_S=()                              # STEP_WEIGHTS[i] per cent for at least STEP_MIN_S[i] seconds
for d in "${step_durations[@]}"; do
  STEP_MIN_S+=("$(dur_seconds "$d")")
done

# time_left_s: seconds until your own deadline (lab6_deploy.timeout). The course kills the script at 180 s, and a
# killed run has no outcome (R-15): leave yourself the time to roll back and write the record.
time_left_s() { calc "$TIMEOUT_S - $(elapsed_s)"; }

# --- the stack ----------------------------------------------------------------------------------------------------------
# stack_curl <curl arguments...>: curl as seen from inside the stack's network. Run by the course the script is on
# that network already; by hand (CADDY_ADMIN_URL unset) it runs inside the edge container, which has curl.
stack_curl() {
  if [[ -n $CADDY_ADMIN_URL ]]; then
    curl "$@"
  else
    docker compose exec -T "$CADDY_SERVICE" curl "$@"
  fi
}

# caddy_admin <METHOD> <path> [<content type> <body>]: one call of Caddy's admin API; prints the answer.
caddy_admin() {
  local method=$1 path=$2 base=${CADDY_ADMIN_URL:-http://127.0.0.1:2019}
  local args=(-sS --fail-with-body --max-time 10 -X "$method")
  if [[ $# -ge 4 ]]; then
    args+=(-H "Content-Type: $3" --data-binary "$4")
  fi
  stack_curl "${args[@]}" "${base%/}$path"
}

# The stack as Compose resolves it (with the course's override, when the course runs the script).
STACK_JSON=$(docker compose config --format json) || die "docker compose config failed for COMPOSE_FILE=$COMPOSE_FILE"

# The Caddyfile is the one in release/compose.yml (the config named $CADDYFILE_CONFIG, as `docker compose config`
# resolves it); set_weights changes the numbers after weighted_round_robin and nothing else, so the stack's file
# and what the script loads never drift apart. Keep `admin 0.0.0.0:2019` in it: POST /load replaces the WHOLE
# configuration, the admin listener included, and without that line the admin API moves to the container's own
# localhost, where the course's runner no longer reaches it.
CADDYFILE_CONFIG=${CADDYFILE_CONFIG:-caddyfile}
CADDYFILE_TEMPLATE=$(jq -er --arg c "$CADDYFILE_CONFIG" '.configs[$c].content' <<<"$STACK_JSON") \
  || die "no config '$CADDYFILE_CONFIG' with inline content in the stack (R-01: configuration goes in through configs: content:)"
n=$(grep -cE 'weighted_round_robin([[:space:]]+[0-9]+)+' <<<"$CADDYFILE_TEMPLATE" || true)
[[ $n == 1 ]] || die "the Caddyfile must have exactly one 'lb_policy weighted_round_robin <weights>' line (it has $n)"

# caddyfile_with_weights <w1> <w2> ...: the stack's Caddyfile with these weights.
caddyfile_with_weights() {
  sed -E "s/weighted_round_robin([[:space:]]+[0-9]+)+/weighted_round_robin $*/" <<<"$CADDYFILE_TEMPLATE"
}

# get_weights: the weights Caddy runs now, space-separated in upstream order, e.g. "90 10".
# weights_by_upstream: the same as lines "<upstream> <weight>", e.g. "svcdesk-canary:8080 10".
WRR='[.. | objects | select(.handler? == "reverse_proxy" and .load_balancing.selection_policy.policy? == "weighted_round_robin")] | first // empty'
get_weights() {
  caddy_admin GET /config/ | jq -r "$WRR"' | .load_balancing.selection_policy.weights | map(tostring) | join(" ")'
}
weights_by_upstream() {
  caddy_admin GET /config/ \
    | jq -r "$WRR"' | [.upstreams, .load_balancing.selection_policy.weights] | transpose[] | "\(.[0].dial) \(.[1])"'
}

# set_weights <stable> <canary>: load the Caddyfile with these weights (whole numbers, in upstream order; a stack
# with a third upstream, such as Stretch 1's recipe, passes three). Refuses all-zero weights (R-06: Caddy 2.11.4
# then answers no request at all), then reads the weights back and fails unless Caddy runs exactly these.
set_weights() {
  local w sum=0 got body
  (( $# >= 2 )) || die "set_weights needs one weight per upstream, e.g. set_weights 90 10"
  for w in "$@"; do
    [[ $w =~ ^[0-9]+$ ]] || die "set_weights: '$w' is not a whole number"
    sum=$(( sum + w ))
  done
  (( sum > 0 )) || die "set_weights $*: refused - with every weight at 0 Caddy 2.11.4 answers no request at all (R-06)"
  body=$(caddyfile_with_weights "$@")
  [[ -n $body ]] || die "set_weights: empty Caddyfile"
  caddy_admin POST /load text/caddyfile "$body" >/dev/null \
    || { log "set_weights $*: Caddy refused the configuration"; return 1; }
  got=$(get_weights) || { log "set_weights $*: could not read the weights back"; return 1; }
  [[ $got == "$*" ]] || { log "set_weights $*: Caddy runs '$got'"; return 1; }
  log "weights now $*"
}

# start_canary <image>: put an image into svcdesk-canary, the one command R-14 allows for it. Only svcdesk-canary is
# recreated; it keeps whatever weight Caddy gives it (put it at 0 first). Waits until the new container answers
# /health. Your own requests to svcdesk-canary are not the users' (R-14), but a search you send counts towards the
# hang's onset like any other (RELEASE-SPEC.md R-30).
start_canary() {
  local image=$1 i
  CANARY_IMAGE=$image docker compose up -d --no-deps --wait svcdesk-canary >&2 \
    || { log "start_canary: compose could not start svcdesk-canary with $image"; return 1; }
  for i in $(seq 1 30); do
    if stack_curl -fsS --max-time 2 http://svcdesk-canary:8080/health >/dev/null 2>&1; then
      log "svcdesk-canary runs $image"
      return 0
    fi
    sleep 1
  done
  log "start_canary: svcdesk-canary did not answer /health within 30 s"
  return 1
}

# --- Prometheus -----------------------------------------------------------------------------------------------------
# prom_query <PromQL> [<time>]: one instant query against your Prometheus, evaluated now or at <time> (Unix seconds).
# The query must return exactly one number (use sum(...) around a vector). Prints it and returns:
#   0  a number (possibly +Inf);
#   1  Prometheus did not answer, refused the query, or returned more than one series;
#   2  NO DATA: an empty result, or NaN (0 divided by 0: nothing to count yet).
# 2 is not a pass and not a failure: what it means for your gate is your decision (the empty-data case, R-28).
# Under set -e, call it inside `if` or with `||`, never bare:
#   if share=$(prom_query "$q"); then ...; else rc=$?; ...; fi
# Two numbers that belong together - a count and its 5xx or its le bucket - must come from the same scrape: read them
# in one query, or give every query of one look the same <time>, a second or two in the past (trap 4):
#   at=$(( $(now_s) - 2 )); n=$(prom_query "$q_all" "$at") && bad=$(prom_query "$q_5xx" "$at") || ...
prom_query() {
  local body n value
  local -a at=()
  [[ -n ${2:-} ]] && at=(--data-urlencode "time=$2")
  body=$(curl -sS --fail-with-body --max-time 5 "${PROMETHEUS_URL%/}/api/v1/query" --data-urlencode "query=$1" \
    ${at[@]+"${at[@]}"} 2>&1) \
    || { log "prom_query: no answer from $PROMETHEUS_URL, or an error: ${body:0:300}"; return 1; }
  [[ $(jq -r '.status' <<<"$body" 2>/dev/null) == success ]] \
    || { log "prom_query: ${body:0:300}"; return 1; }
  case $(jq -r '.data.resultType' <<<"$body") in
    scalar) value=$(jq -r '.data.result[1]' <<<"$body") ;;
    vector)
      n=$(jq '.data.result | length' <<<"$body")
      (( n == 0 )) && return 2
      (( n == 1 )) || { log "prom_query: $n series, expected one (aggregate with sum): $1"; return 1; }
      value=$(jq -r '.data.result[0].value[1]' <<<"$body") ;;
    *) log "prom_query: a range or string result, expected one number: $1"; return 1 ;;
  esac
  [[ $value == NaN ]] && return 2
  printf '%s\n' "$value"
}

# --- the change record (R-23, R-24, R-27) ---------------------------------------------------------------------------
# Your decisions about this change, the same for every run. The record check accepts only the values listed.
CHANGE_TYPE=standard             # standard | normal | emergency
RISK=low                         # low | medium | high
ROLLBACK_PLAN="weights back to 100/0 through the admin API in one call (never 0/0); the stable 2.0.0 build serves every request throughout"

STABLE_IMAGE=$(jq -r '.services["svcdesk-stable"].image // empty' <<<"$STACK_JSON")
[[ -n $STABLE_IMAGE ]] || die "the stack has no service svcdesk-stable (R-01)"

ACTIONS=()
RECORD_WRITTEN=0

# yaml_str <text>: a quoted YAML string (a JSON string is one).
yaml_str() { jq -Rn --arg s "$1" '$s'; }

# record_action <autonomy> <what the script did> [<approval>]: one entry of `actions`, stamped now. The autonomy
# ladder of Lecture 6: read-only, suggest, approve-then-act, closed-loop. approve-then-act needs the approval that
# existed before the run (a change ticket, a CAB decision): nobody can approve during it (R-24).
record_action() {
  local autonomy=$1 text=$2 approval=${3:-} entry
  case $autonomy in
    read-only|suggest|approve-then-act|closed-loop) ;;
    *) die "record_action: autonomy '$autonomy' is not one of read-only, suggest, approve-then-act, closed-loop" ;;
  esac
  entry="{at: $(now_utc), action: $(yaml_str "$text"), autonomy: $autonomy"
  if [[ $autonomy == approve-then-act ]]; then
    [[ ${#approval} -ge 5 ]] || die "record_action: approve-then-act needs the approval it acts on (R-24)"
    entry+=", approval: $(yaml_str "$approval")"
  fi
  ACTIONS+=("$entry}")
  log "action [$autonomy] $text"
}

# record_body: the prose below the front matter, read by the lecturer (R-27). Write yours: it is the same reasoning
# for every run, and you may add what this run saw (the variables of the script are in scope).
record_body() {
  cat <<'EOF'
# Change record

## Why this change type

An unattended release with an automatic gate is a standard change here because the procedure, not the candidate, is
what is pre-authorised: the same script, the same plan (10 % then 50 %) and the same thresholds are used for every
candidate, they are written in deploy.config.yaml before the run, and the evidence that the procedure is understood
is the set of practice runs committed under changes/ (an honest candidate promoted, an errors, a slow and a hanging
candidate rolled back, each with its measured blast radius). The risk is bounded by arithmetic, not by hope: at most
10 % of the users are on an unproven candidate, and the gate looks every 5 s. It would become a normal change if
the candidate changed what the gate cannot see (a schema, a new dependency, a write path), if the plan started
above 20 %, or if the gate had never been seen rolling anything back; an emergency change would skip the canary
and is exactly what this procedure exists to avoid.

## Risk and what bounds it

While a candidate is in the canary at most 10 % of the searches reach it, about 4 a second at the course's 40
searches a second. A candidate that answers errors or is slow costs c + R x w x q x D, about 5 + 40 x 0.1 x 0.3 x
12, roughly 20 to 35 failed searches; one that hangs costs R x w x D, up to about 80, because it is seen only as
searches that stop arriving. What stops it: a share of 5xx above 10 % with at least 5 bad searches, a share slower
than the SLO threshold above 17.5 % with at least 8 slow searches, the canary receiving less than 30 % of the
searches its weight predicts from the stable build's own count, a step that has not seen its minimum requests, and
the script's own deadline, which rolls back. What stays unbounded: a defect that shows only in a path the traffic
does not exercise, and a candidate that degrades slowly over minutes, which a canary of one minute cannot see.

## The actions and their autonomy

Reading Prometheus changes nothing (read-only). Starting the candidate in the canary container and moving a weight
are decided by the script from its own readings and carried out without a person (closed-loop): both are
undone by one call to the admin API.
EOF
}

# write_record <promoted|rolled-back> <reason>: $RELEASE_RECORD_DIR/CHANGE.md with R-23's front matter.
write_record() {
  local outcome=$1 reason=$2 finished a
  finished=$(now_utc)
  case $CHANGE_TYPE in standard|normal|emergency) ;; *) log "WARNING: change_type '$CHANGE_TYPE' is not standard, normal or emergency" ;; esac
  case $RISK in low|medium|high) ;; *) log "WARNING: risk '$RISK' is not low, medium or high" ;; esac
  (( ${#ROLLBACK_PLAN} >= 20 )) || log "WARNING: rollback_plan is shorter than 20 characters"
  (( ${#reason} >= 10 )) || log "WARNING: reason is shorter than 10 characters"
  (( ${#ACTIONS[@]} >= 3 )) || log "WARNING: ${#ACTIONS[@]} actions recorded; R-24 wants at least three"
  mkdir -p "$RELEASE_RECORD_DIR"
  {
    echo "---"
    echo "lab6_change:"
    echo "  id: CHG-${STARTED//[-:]/}"
    echo "  candidate: $(yaml_str "$CANDIDATE")"
    echo "  stable: $(yaml_str "$STABLE_IMAGE")"
    echo "  strategy: $RELEASE_STRATEGY"
    echo "  change_type: $CHANGE_TYPE"
    echo "  risk: $RISK"
    echo "  rollback_plan: $(yaml_str "$ROLLBACK_PLAN")"
    echo "  started: $STARTED"
    echo "  finished: $finished"
    echo "  outcome: $outcome"
    echo "  reason: $(yaml_str "$reason")"
    echo "  actions:"
    for a in "${ACTIONS[@]}"; do
      echo "    - $a"
    done
    echo "---"
    record_body
  } >"$RELEASE_RECORD_DIR/CHANGE.md"
  RECORD_WRITTEN=1
  log "record: $RELEASE_RECORD_DIR/CHANGE.md"
}

# finish <promoted|rolled-back> <reason>: write the record and exit 0 or 3 (R-15). Call it only once the routing it
# reports is in place. In a canary run it checks Caddy first - promoted: every upstream but svcdesk-canary at 0;
# rolled back: svcdesk-canary at 0 - and exits 1, a run without an outcome, when the weights disagree.
finish() {
  local outcome=$1 reason=$2 weights canary others
  case $outcome in promoted|rolled-back) ;; *) die "finish: the outcome is promoted or rolled-back, not '$outcome'" ;; esac
  if [[ $RELEASE_STRATEGY == canary ]]; then
    weights=$(weights_by_upstream) || die "finish: could not read Caddy's weights"
    canary=$(awk '$1 == "svcdesk-canary:8080" { print $2 }' <<<"$weights")
    others=$(awk '$1 != "svcdesk-canary:8080" { s += $2 } END { print s + 0 }' <<<"$weights")
    if [[ $outcome == promoted ]] && ! (( ${canary:-0} > 0 && others == 0 )); then
      die "finish promoted, but Caddy's weights are: $(tr '\n' ' ' <<<"$weights")- the stable build still takes requests"
    fi
    if [[ $outcome == rolled-back ]] && (( ${canary:-0} != 0 )); then
      die "finish rolled-back, but Caddy's weights are: $(tr '\n' ' ' <<<"$weights")- the candidate still takes requests"
    fi
  fi
  write_record "$outcome" "$reason"
  log "outcome: $outcome - $reason ($(elapsed_s) s)"
  if [[ $outcome == promoted ]]; then exit 0; else exit 3; fi
}

on_exit() {
  local rc=$?
  if (( RECORD_WRITTEN == 0 )); then
    log "exited with status $rc before finish: no record, no outcome (R-15, R-23)"
  fi
}
trap on_exit EXIT

log "candidate $CANDIDATE, stable $STABLE_IMAGE, strategy $RELEASE_STRATEGY"
log "config: SLO window $SLO_WINDOW; availability $AVAILABILITY_OBJECTIVE (max burn $AVAILABILITY_MAX_BURN);" \
    "latency $LATENCY_OBJECTIVE under ${LATENCY_THRESHOLD_S}s (max burn $LATENCY_MAX_BURN);" \
    "min_requests $MIN_REQUESTS; interval ${INTERVAL_S}s; timeout ${TIMEOUT_S}s;" \
    "steps ${STEP_WEIGHTS[*]} % for ${STEP_MIN_S[*]} s"
log "Prometheus $PROMETHEUS_URL; Caddy admin ${CADDY_ADMIN_URL:-via docker compose exec $CADDY_SERVICE}"

# =====================================================================================================================
# The gate
# =====================================================================================================================
# Canary release in steps (deploy.config.yaml). At every look, every $INTERVAL_S seconds, the script reads the canary's
# searches from OUR Prometheus, all queries at the same instant `at` (two seconds in the past, so that the last scrape
# is in), and decides: the step fails, the step passes, or it keeps waiting. A step fails when
#   - availability: at least MIN_BAD_AVAIL canary searches answered 5xx and their share is above
#     max_burn_rate x (1 - objective) - never on the first 5xx: kb-index fails 0.15 to 0.4 % of searches for every build;
#   - latency: at least MIN_BAD_LAT searches slower than the SLO threshold and their share above its threshold;
#   - the canary stopped receiving its share: it got less than 30 % of the searches its weight predicts from the stable
#     build's own count in the same window (the hang is observed as nothing, so "no bad searches" cannot mean healthy);
#   - there is no data for 3 looks in a row, or Prometheus fails 3 times in a row (we cannot see: roll back).
# A step passes only when its min_duration is over, the canary has seen MIN_REQUESTS searches, nothing above failed,
# and the last look had data. No data is never a pass.
MIN_BAD_AVAIL=5
MIN_BAD_LAT=8
ARRIVAL_WINDOW=10          # seconds: two scrapes at 5 s, and short enough to see a canary stop within a step
ARRIVAL_RATIO=0.3          # the canary must receive at least this share of the searches its weight predicts
ARRIVAL_FROM=20            # arrivals are judged from this second of a step: Prometheus shows the first data after ~10 s
SHARE_WINDOW=30            # seconds, at most: the windows are never longer than the step has run
LOOK_LAG=2                 # seconds before now at which every query of a look is evaluated

AV_THRESHOLD=$(calc "$AVAILABILITY_MAX_BURN * (1 - $AVAILABILITY_OBJECTIVE)")
LAT_THRESHOLD=$(calc "$LATENCY_MAX_BURN * (1 - $LATENCY_OBJECTIVE)")
log "gate: 5xx share above $AV_THRESHOLD with >= $MIN_BAD_AVAIL bad; slower than ${LATENCY_THRESHOLD_S}s share above $LAT_THRESHOLD with >= $MIN_BAD_LAT slow;" \
    "arrivals below ${ARRIVAL_RATIO} of the weight's prediction; min_requests $MIN_REQUESTS"

SEL='job="svcdesk", http_route="/kb/search"'
LE=$(calc "$LATENCY_THRESHOLD_S")          # 0.2 -> "0.2": Prometheus stores le as text (the ladder holds this boundary)

# q_count <track> <window seconds>, q_5xx, q_fast: the counts of one track over a window
q_count() { echo "sum(increase(http_server_request_duration_seconds_count{$SEL, track=\"$1\"}[${2}s]))"; }
q_5xx()   { echo "sum(increase(http_server_request_duration_seconds_count{$SEL, track=\"$1\", http_response_status_code=~\"5..\"}[${2}s])) or vector(0)"; }
q_fast()  { echo "sum(increase(http_server_request_duration_seconds_bucket{$SEL, track=\"$1\", le=\"$LE\"}[${2}s])) or vector(0)"; }

# confirm_routing <promoted|rolled-back>: ITSM-103 of our Lab 4 postmortem. The alert's 5-minute window reported the
# recovery about a minute after the fault had ended, so the "recovered" time was wrong by the width of the window.
# After the routing changes we do not wait for a long window to tell us: fourteen seconds later we read the two tracks over
# a 10 s window and log which build the users are on now (the canary's share of the last 10 s).
confirm_routing() {
  local outcome=$1 at c s share
  sleep 14
  at=$(( $(now_s) - 2 ))
  c=$(prom_query "$(q_count canary 10)" "$at") || c=0
  s=$(prom_query "$(q_count stable 10)" "$at") || s=0
  share=$(calc "($c + $s) > 0 ? 100 * $c / ($c + $s) : 0")
  log "confirm ($outcome): in the last 10 s the canary answered $c and the stable build $s searches (canary share $share %)"
  record_action read-only "confirm the routing from Prometheus over a 10 s window after the change ($outcome): canary share $share %"
}

# rollback_now <reason>: back to the stable build in ONE call (100/0, never 0/0), then the record and exit 3.
rollback_now() {
  local reason=$1
  log "ROLLBACK: $reason"
  set_weights 100 0 0 || { sleep 2; set_weights 100 0 0; } || die "could not set weights 100/0/0"
  record_action closed-loop "set weights 100/0/0 (roll back): $reason"
  confirm_routing rolled-back
  finish rolled-back "$reason"
}

# gate_phase <label> <min seconds> <canary/stable arrivals expected> <min requests>
# One phase of the release (the shadow, or one weighted step), looked at every $INTERVAL_S seconds until it passes;
# a failure rolls back and exits. <expected> is the canary's arrivals per stable arrival in the same window: 1 in the
# shadow (every search is mirrored), w/(100-w) at a weight of w per cent.
gate_phase() {
  local label=$1 min_s=$2 factor=$3 min_req=$4
  local phase_start se left look=0 nodata=0 promfail=0 at win stepwin rc total
  local arrived_ok c_arr s_arr expected bad5 fast slow av_share lat_share step_total
  phase_start=$(now_s)
  while true; do
    sleep "$INTERVAL_S"
    se=$(( $(now_s) - phase_start ))
    left=$(time_left_s)
    if check "$left < 12"; then
      rollback_now "own deadline ($TIMEOUT_S s) is near in $label: the candidate was not proven in time"
    fi
    look=$(( look + 1 ))
    at=$(( $(now_s) - LOOK_LAG ))
    # windows: never longer than the phase has run (the SRE Workbook), never above SHARE_WINDOW
    win=$(( se - LOOK_LAG )); (( win > SHARE_WINDOW )) && win=$SHARE_WINDOW; (( win < ARRIVAL_WINDOW )) && win=$ARRIVAL_WINDOW
    stepwin=$(( se - LOOK_LAG )); (( stepwin < ARRIVAL_WINDOW )) && stepwin=$ARRIVAL_WINDOW

    rc=0; total=$(prom_query "$(q_count canary "$win")" "$at") || rc=$?
    if (( rc == 1 )); then
      promfail=$(( promfail + 1 )); log "look $look: Prometheus did not answer ($promfail in a row)"
      (( promfail >= 3 )) && rollback_now "Prometheus failed 3 looks in a row: the canary cannot be seen"
      continue
    fi
    promfail=0
    # arrivals: the canary against the stable build's own count in the same window
    arrived_ok=1
    if (( se >= ARRIVAL_FROM )); then
      c_arr=$(prom_query "$(q_count canary "$ARRIVAL_WINDOW")" "$at") || c_arr=0
      s_arr=$(prom_query "$(q_count stable "$ARRIVAL_WINDOW")" "$at") || s_arr=0
      expected=$(calc "$s_arr * $factor")
      if check "$expected >= 10 && $c_arr < $ARRIVAL_RATIO * $expected"; then
        record_action read-only "read the canary's arrivals from Prometheus ($label, look $look)"
        rollback_now "the canary stopped receiving searches in $label: $c_arr in the last ${ARRIVAL_WINDOW}s against about $(calc "int($expected)") expected from the stable build's $s_arr (hang)"
      fi
      if (( rc == 2 )); then arrived_ok=0; fi
    fi
    if (( rc == 2 )); then
      nodata=$(( nodata + 1 ))
      log "look $look ($label, ${se}s): no data from the canary yet ($nodata in a row)"
      (( nodata >= 3 && se >= ARRIVAL_FROM )) && rollback_now "no data from the canary for $nodata looks in a row in $label: not a pass"
      continue
    fi
    nodata=0
    if check "$total <= 0"; then
      nodata=$(( nodata + 1 )); log "look $look ($label, ${se}s): the canary's window holds 0 searches ($nodata in a row)"
      (( nodata >= 3 && se >= ARRIVAL_FROM )) && rollback_now "the canary received no search for $nodata looks in a row in $label: not a pass"
      continue
    fi

    bad5=$(prom_query "$(q_5xx canary "$win")" "$at") || bad5=0
    fast=$(prom_query "$(q_fast canary "$win")" "$at") || fast=$total
    slow=$(calc "($total - $fast) > 0 ? ($total - $fast) : 0")
    av_share=$(calc "$bad5 / $total")
    lat_share=$(calc "$slow / $total")
    log "look $look ($label, ${se}s, window ${win}s): canary searches $total, 5xx $bad5 (share $av_share, limit $AV_THRESHOLD), slower than ${LE}s $slow (share $lat_share, limit $LAT_THRESHOLD)"
    record_action read-only "read the canary's availability and latency SLIs from Prometheus ($label, look $look)"

    if check "$bad5 >= $MIN_BAD_AVAIL && $av_share > $AV_THRESHOLD"; then
      rollback_now "availability in $label: $bad5 of $total canary searches answered 5xx ($(calc "100 * $av_share") %) against a $(calc "100 * $AV_THRESHOLD") % threshold"
    fi
    if check "$slow >= $MIN_BAD_LAT && $lat_share > $LAT_THRESHOLD"; then
      rollback_now "latency in $label: $slow of $total canary searches slower than ${LE}s ($(calc "100 * $lat_share") %) against a $(calc "100 * $LAT_THRESHOLD") % threshold"
    fi

    # the phase's own total since it began (never a window longer than the phase has run)
    step_total=$(prom_query "$(q_count canary "$stepwin")" "$at") || step_total=0
    if (( se >= min_s )) && check "$step_total >= $min_req" && (( arrived_ok == 1 )) && (( se >= ARRIVAL_FROM )); then
      log "$label passed at ${se}s: $step_total canary searches, 5xx share $av_share, slow share $lat_share"
      LAST_PHASE="$label: 5xx share $av_share, slow share $lat_share over $total canary searches"
      return 0
    fi
  done
}

start_canary "$CANDIDATE" || die "the candidate did not start"
record_action closed-loop "start svcdesk-canary with the candidate at weight 0"

# Wait until Prometheus scrapes the canary (the new container is a new target state), so the first look is not blind.
for _ in $(seq 1 12); do
  if up=$(prom_query 'sum(up{job="svcdesk", track="canary"})') && check "$up >= 1"; then break; fi
  sleep 2
done
record_action read-only "read the canary target's up from Prometheus before sending any traffic"

# Stretch 1 (R-29): the shadow. Before any user reaches the candidate, nginx copies every live search to it and
# throws its answers away (weights stable/canary/shadow = 0 0 100: users get 2.0.0 through nginx). The hang answers
# at most 120 searches and a copy stream of 40 a second exhausts that in 3 s, so the shadow runs until the canary
# track has counted min_requests searches and has not stopped: a candidate that fails here never touches a user.
SHADOW_TOOL=$(yq -r '.lab6_deploy.shadow.tool // ""' "$CONFIG_FILE")
SHADOW_MIN_REQUESTS=$(yq -r '.lab6_deploy.shadow.min_requests // 0' "$CONFIG_FILE")
SHADOW_MIN_S=25
LAST_PHASE=""
if [[ -n $SHADOW_TOOL ]] && (( SHADOW_MIN_REQUESTS > 0 )); then
  set_weights 0 0 100 || rollback_now "could not start the shadow (weights 0/0/100)"
  record_action closed-loop "set weights 0/0/100 (shadow: $SHADOW_TOOL mirrors live searches to the candidate, answers thrown away)"
  gate_phase "shadow" "$SHADOW_MIN_S" 1 "$SHADOW_MIN_REQUESTS"
fi

for i in "${!STEP_WEIGHTS[@]}"; do
  w=${STEP_WEIGHTS[$i]}
  set_weights $(( 100 - w )) "$w" 0 || rollback_now "could not set weights $(( 100 - w ))/$w/0"
  record_action closed-loop "set weights $(( 100 - w ))/$w/0 (step $(( i + 1 )) of ${#STEP_WEIGHTS[@]}, at least ${STEP_MIN_S[$i]}s)"
  gate_phase "step $(( i + 1 )) at ${w} %" "${STEP_MIN_S[$i]}" "$(calc "$w / (100 - $w)")" "$MIN_REQUESTS"
done

set_weights 0 100 0 || die "could not promote: weights 0/100/0 refused"
record_action closed-loop "set weights 0/100/0 (promote: every phase passed)"
confirm_routing promoted
finish promoted "all phases passed (last: $LAST_PHASE); the candidate serves every request"
