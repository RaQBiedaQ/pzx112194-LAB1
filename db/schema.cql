-- ai-generated: 60% - Claude proposed the keys and the numbers of buckets from DATA-SPEC.md D-05 and section 8; the student reviewed the arithmetic (EVIDENCE.md, ## Model)
-- Lab 7 schema: query-first, one table per query. A partition must stay under 1,000 rows on any graded slice (D-05:
-- at most 12,000 events of one actor, 1,500 of one repository), so each high-volume key is split into buckets by
-- event_id mod B. `day` is part of the key to bound a partition's growth over time (it divides nothing inside one slice).
CREATE KEYSPACE IF NOT EXISTS gh
  WITH replication = {'class': 'NetworkTopologyStrategy', 'replication_factor': 3};

-- Query repo_events. B = 4: 1,500 events / 4 = 375 rows per bucket on average, spread about 19.
CREATE TABLE IF NOT EXISTS gh.events_by_repo (
  repo text,
  day date,
  bucket int,
  created_at timestamp,
  event_id bigint,
  type text,
  actor text,
  PRIMARY KEY ((repo, day, bucket), created_at, event_id)
);

-- Query actor_events. B = 32: 12,000 events / 32 = 375 rows per bucket on average, spread about 19.
CREATE TABLE IF NOT EXISTS gh.events_by_actor (
  actor text,
  day date,
  bucket int,
  created_at timestamp,
  event_id bigint,
  type text,
  repo text,
  PRIMARY KEY ((actor, day, bucket), created_at, event_id)
);

-- Query ticket_events. One partition per ticket: at most four rows (one per lifecycle phase), so no bucket.
CREATE TABLE IF NOT EXISTS gh.events_by_ticket (
  ticket_id text,
  at timestamp,
  phase text,
  priority text,
  state text,
  PRIMARY KEY ((ticket_id), at, phase)
);
