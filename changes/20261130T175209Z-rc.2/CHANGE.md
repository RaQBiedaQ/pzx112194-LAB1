---
lab6_change:
  id: CHG-20261130T175209Z
  candidate: "itsmlab.local/lab6-candidate:f0f7ef54bd46"
  stable: "ghcr.io/swasik/svcdesk-v2-seeded:2.0.0"
  strategy: canary
  change_type: standard
  risk: low
  rollback_plan: "weights back to 100/0 through the admin API in one call (never 0/0); the stable 2.0.0 build serves every request throughout"
  started: 2026-11-30T17:52:09Z
  finished: 2026-11-30T17:53:52Z
  outcome: promoted
  reason: "all phases passed (last: step 2 at 50 %: 5xx share 0.003333333333, slow share 0 over 359.9760015998934 canary searches); the candidate serves every request"
  actions:
    - {at: 2026-11-30T17:52:11Z, action: "start svcdesk-canary with the candidate at weight 0", autonomy: closed-loop}
    - {at: 2026-11-30T17:52:11Z, action: "read the canary target's up from Prometheus before sending any traffic", autonomy: read-only}
    - {at: 2026-11-30T17:52:11Z, action: "set weights 0/0/100 (shadow: nginx mirrors live searches to the candidate, answers thrown away)", autonomy: closed-loop}
    - {at: 2026-11-30T17:52:26Z, action: "read the canary's availability and latency SLIs from Prometheus (shadow, look 3)", autonomy: read-only}
    - {at: 2026-11-30T17:52:31Z, action: "read the canary's availability and latency SLIs from Prometheus (shadow, look 4)", autonomy: read-only}
    - {at: 2026-11-30T17:52:36Z, action: "read the canary's availability and latency SLIs from Prometheus (shadow, look 5)", autonomy: read-only}
    - {at: 2026-11-30T17:52:36Z, action: "set weights 90/10/0 (step 1 of 2, at least 40s)", autonomy: closed-loop}
    - {at: 2026-11-30T17:52:41Z, action: "read the canary's availability and latency SLIs from Prometheus (step 1 at 10 %, look 1)", autonomy: read-only}
    - {at: 2026-11-30T17:52:46Z, action: "read the canary's availability and latency SLIs from Prometheus (step 1 at 10 %, look 2)", autonomy: read-only}
    - {at: 2026-11-30T17:52:52Z, action: "read the canary's availability and latency SLIs from Prometheus (step 1 at 10 %, look 3)", autonomy: read-only}
    - {at: 2026-11-30T17:52:57Z, action: "read the canary's availability and latency SLIs from Prometheus (step 1 at 10 %, look 4)", autonomy: read-only}
    - {at: 2026-11-30T17:53:02Z, action: "read the canary's availability and latency SLIs from Prometheus (step 1 at 10 %, look 5)", autonomy: read-only}
    - {at: 2026-11-30T17:53:07Z, action: "read the canary's availability and latency SLIs from Prometheus (step 1 at 10 %, look 6)", autonomy: read-only}
    - {at: 2026-11-30T17:53:12Z, action: "read the canary's availability and latency SLIs from Prometheus (step 1 at 10 %, look 7)", autonomy: read-only}
    - {at: 2026-11-30T17:53:17Z, action: "read the canary's availability and latency SLIs from Prometheus (step 1 at 10 %, look 8)", autonomy: read-only}
    - {at: 2026-11-30T17:53:17Z, action: "set weights 50/50/0 (step 2 of 2, at least 20s)", autonomy: closed-loop}
    - {at: 2026-11-30T17:53:23Z, action: "read the canary's availability and latency SLIs from Prometheus (step 2 at 50 %, look 1)", autonomy: read-only}
    - {at: 2026-11-30T17:53:28Z, action: "read the canary's availability and latency SLIs from Prometheus (step 2 at 50 %, look 2)", autonomy: read-only}
    - {at: 2026-11-30T17:53:33Z, action: "read the canary's availability and latency SLIs from Prometheus (step 2 at 50 %, look 3)", autonomy: read-only}
    - {at: 2026-11-30T17:53:38Z, action: "read the canary's availability and latency SLIs from Prometheus (step 2 at 50 %, look 4)", autonomy: read-only}
    - {at: 2026-11-30T17:53:38Z, action: "set weights 0/100/0 (promote: every phase passed)", autonomy: closed-loop}
    - {at: 2026-11-30T17:53:52Z, action: "confirm the routing from Prometheus over a 10 s window after the change (promoted): canary share 100 %", autonomy: read-only}
---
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
