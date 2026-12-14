-- ai-generated: 70% - Claude adapted the course's example to my events_by_actor (same columns, types and key); the choice of the indexed column and the reasoning in stretch/index.md are checked by me against the ring's output
-- Stretch 3 (D-23): a secondary index is a materialized view. My keyspace gh (tablets, RF 3) refuses an index on the
-- one-rack ring, so the index goes on a copy of events_by_actor in a keyspace with tablets disabled.

CREATE KEYSPACE IF NOT EXISTS gh_vnodes
  WITH replication = {'class': 'NetworkTopologyStrategy', 'replication_factor': 3}
  AND tablets = {'enabled': false};

CREATE TABLE IF NOT EXISTS gh_vnodes.events_by_actor (
  actor text,
  day date,
  bucket int,
  created_at timestamp,
  event_id bigint,
  type text,
  repo text,
  PRIMARY KEY ((actor, day, bucket), created_at, event_id)
);

-- The index is on repo: "which events touched this repository, whoever the actor was" is the question the base
-- table cannot answer without a scan. Its view is named repo_idx_index and is partitioned by repo.
CREATE INDEX IF NOT EXISTS repo_idx ON gh_vnodes.events_by_actor (repo);
