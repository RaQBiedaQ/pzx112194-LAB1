---
lab6_change:
  id: CHG-20261130T172104Z
  candidate: "itsmlab.local/lab6-candidate:6f7e3e043d64"
  stable: "ghcr.io/swasik/svcdesk-v2-seeded:2.0.0"
  strategy: canary
  change_type: standard
  risk: low
  rollback_plan: "weights back to 100/0 through the admin API in one call (never 0/0); the stable 2.0.0 build serves every request throughout"
  started: 2026-11-30T17:21:04Z
  finished: 2026-11-30T17:22:28Z
  outcome: promoted
  reason: "all 2 steps passed (last look: 5xx share 0.005, slow share 0 over 360 canary searches); the candidate serves every request"
  actions:
    - {at: 2026-11-30T17:21:06Z, action: "start svcdesk-canary with the candidate at weight 0", autonomy: closed-loop}
    - {at: 2026-11-30T17:21:06Z, action: "read the canary target's up from Prometheus before sending any traffic", autonomy: read-only}
    - {at: 2026-11-30T17:21:06Z, action: "set weights 90/10 (step 1 of 2, at least 60s)", autonomy: closed-loop}
    - {at: 2026-11-30T17:21:21Z, action: "read the canary's availability and latency SLIs from Prometheus (look 3)", autonomy: read-only}
    - {at: 2026-11-30T17:21:26Z, action: "read the canary's availability and latency SLIs from Prometheus (look 4)", autonomy: read-only}
    - {at: 2026-11-30T17:21:31Z, action: "read the canary's availability and latency SLIs from Prometheus (look 5)", autonomy: read-only}
    - {at: 2026-11-30T17:21:37Z, action: "read the canary's availability and latency SLIs from Prometheus (look 6)", autonomy: read-only}
    - {at: 2026-11-30T17:21:42Z, action: "read the canary's availability and latency SLIs from Prometheus (look 7)", autonomy: read-only}
    - {at: 2026-11-30T17:21:47Z, action: "read the canary's availability and latency SLIs from Prometheus (look 8)", autonomy: read-only}
    - {at: 2026-11-30T17:21:52Z, action: "read the canary's availability and latency SLIs from Prometheus (look 9)", autonomy: read-only}
    - {at: 2026-11-30T17:21:57Z, action: "read the canary's availability and latency SLIs from Prometheus (look 10)", autonomy: read-only}
    - {at: 2026-11-30T17:22:02Z, action: "read the canary's availability and latency SLIs from Prometheus (look 11)", autonomy: read-only}
    - {at: 2026-11-30T17:22:08Z, action: "read the canary's availability and latency SLIs from Prometheus (look 12)", autonomy: read-only}
    - {at: 2026-11-30T17:22:08Z, action: "set weights 50/50 (step 2 of 2, at least 20s)", autonomy: closed-loop}
    - {at: 2026-11-30T17:22:13Z, action: "read the canary's availability and latency SLIs from Prometheus (look 1)", autonomy: read-only}
    - {at: 2026-11-30T17:22:18Z, action: "read the canary's availability and latency SLIs from Prometheus (look 2)", autonomy: read-only}
    - {at: 2026-11-30T17:22:23Z, action: "read the canary's availability and latency SLIs from Prometheus (look 3)", autonomy: read-only}
    - {at: 2026-11-30T17:22:28Z, action: "read the canary's availability and latency SLIs from Prometheus (look 4)", autonomy: read-only}
    - {at: 2026-11-30T17:22:28Z, action: "set weights 0/100 (promote: every step passed)", autonomy: closed-loop}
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
