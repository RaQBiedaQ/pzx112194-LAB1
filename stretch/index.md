<!-- ai-generated: 70% - Claude wrote the explanation from the ring's output, which is pasted exactly as cqlsh printed it; I ran the commands and checked the reasoning -->
# Stretch 3: a secondary index is a materialized view

`stretch/index.cql` creates a keyspace `gh_vnodes` with `tablets = {'enabled': false}` (my keyspace `gh` uses tablets with RF 3 on a one-rack ring, which refuses indexes), a copy of `events_by_actor` in it with the same columns, types and key, and an index `repo_idx` on its `repo` column.

## `system_schema.views` before applying the file

```
$ docker compose -f ring/compose.yml exec n1 cqlsh -e "SELECT keyspace_name, view_name, base_table_name FROM system_schema.views;"

 keyspace_name | view_name | base_table_name
---------------+-----------+-----------------


(0 rows)
```

## After `Get-Content stretch\index.cql | docker compose -f ring/compose.yml exec -T n1 cqlsh`

```
$ docker compose -f ring/compose.yml exec n1 cqlsh -e "SELECT keyspace_name, view_name, base_table_name FROM system_schema.views;"

 keyspace_name | view_name      | base_table_name
---------------+----------------+-----------------
     gh_vnodes | repo_idx_index | events_by_actor

(1 rows)
```

I created an index and never a view, yet the database holds a view named after the index with `_index` appended. Its columns:

```
$ docker compose -f ring/compose.yml exec n1 cqlsh -e "SELECT column_name, kind, position, type FROM system_schema.columns WHERE keyspace_name = 'gh_vnodes' AND table_name = 'repo_idx_index';"

 column_name | kind          | position | type
-------------+---------------+----------+-----------
       actor |    clustering |        1 |      text
      bucket |    clustering |        3 |       int
  created_at |    clustering |        4 | timestamp
         day |    clustering |        2 |      date
    event_id |    clustering |        5 |    bigint
   idx_token |    clustering |        0 |    bigint
        repo | partition_key |        0 |      text

(7 rows)
```

## What it means for the column I chose

The indexed column `repo` became the partition key of the view, and the whole primary key of my table follows as clustering columns (after `idx_token`, the token of the base partition). A secondary index is therefore a second table, maintained by the database for me, partitioned by the indexed column. The consequence is that my own arithmetic of D-05 applies to it too, and the buckets of the base table do not carry over: `events_by_actor` is cut into 32 partitions per actor and day by `bucket`, but the view puts every row of one repository into a single partition, because `repo` alone is its partition key. A repository with 1,500 events (the bound of D-05) would be a partition of 1,500 rows in the view, above the threshold of 1,000, so the database would convict the view (and with it the table it serves, D-12) even though the base table is fine. On the practice slice the largest repository has 521 events, which is why this would pass there and fail on a graded slice that is allowed more. This is the same reason `events_by_repo` exists as a table of its own with `bucket` in its key: an index on a column of high skew is a hot-partition schema made for you. An index fits a column whose values are many and evenly used (a ticket id, say); it does not fit `type`, where one value (`PushEvent`) holds most of the stream, or an actor and a repository without a bucket.
