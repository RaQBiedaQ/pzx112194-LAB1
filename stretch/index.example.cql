-- ai-generated: ??% - TODO one line on how (this example is the course's; say what you changed)
-- Stretch 3 (DATA-SPEC.md D-23): a secondary index is a materialized view. An example to start stretch/index.cql from;
-- every TODO is yours. Your keyspace of db/schema.cql (D-03: tablets, RF 3) refuses an index on the one-rack ring:
--   "Materialized views and secondary indexes are not supported on the keyspace '...': The keyspace '...' is
--    required to be RF-rack-valid. That condition is violated for DC 'datacenter1': RF=3 vs. rack count=1."
-- so the index goes on a copy of one of your tables in a keyspace with tablets disabled. The checker applies this file
-- on its own ring and looks for the index's view in system_schema.views; keep IF NOT EXISTS, so applying it twice
-- is harmless.
--
--   docker compose -f ring/compose.yml exec n1 cqlsh -e "SELECT keyspace_name, view_name, base_table_name FROM system_schema.views;"
--   docker compose -f ring/compose.yml exec -T n1 cqlsh < stretch/index.cql
--   docker compose -f ring/compose.yml exec n1 cqlsh -e "SELECT keyspace_name, view_name, base_table_name FROM system_schema.views;"

CREATE KEYSPACE IF NOT EXISTS gh_vnodes
  WITH replication = {'class': 'NetworkTopologyStrategy', 'replication_factor': 3}
  AND tablets = {'enabled': false};

-- TODO a copy of one of your tables of db/schema.cql: the same columns and the same PRIMARY KEY, in gh_vnodes
CREATE TABLE IF NOT EXISTS gh_vnodes.TODO_table (
  TODO_columns text,
  PRIMARY KEY (TODO_key)
);

-- TODO the index: on which column, and why that one? Name it, so that its view's name is predictable
-- (<index name>_index).
CREATE INDEX IF NOT EXISTS TODO_idx ON gh_vnodes.TODO_table (TODO_column);
