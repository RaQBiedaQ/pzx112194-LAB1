<!-- ai-generated: 100% - Claude Code (Opus 5.5) wrote and tested these recipes from the course's Lab 7 design; the lecturer reviews them -->
# Lab 7 Stretch - four options, any two

Each option lifts the grade band equally; any two of the four earn Stretch. The rules are DATA-SPEC.md section 7
(D-21 to D-24); this folder has a starting point for each. Every recipe was run on 30 September 2026 against the
package's `ring/compose.yml` (ScyllaDB 2026.3.2, three nodes, `--smp 1 --memory 1G`), and again on 11 December 2026 on
2026.4.1, the pin since then; the data, the queries and the write-ups are yours.

| option | rule | what you add to your repository | starting point |
|---|---|---|---|
| 1 `vector-search` | D-21 | `stretch/vector/`: a compose file, `vector.cql`, `transcript.md` | [vector/compose.override.yml](vector/compose.override.yml), [vector/vector.example.cql](vector/vector.example.cql) |
| 2 `alternator` | D-22 | `stretch/alternator/requests.jsonl` and `responses.jsonl` | [alternator/compose.override.yml](alternator/compose.override.yml), [alternator/send.sh](alternator/send.sh), [alternator/requests.example.jsonl](alternator/requests.example.jsonl) |
| 3 `index-is-a-view` | D-23 | `stretch/index.cql` and `stretch/index.md` | [index.example.cql](index.example.cql) |
| 4 `shard-per-core` | D-24 | `stretch/shards.md` (and the override you ran) | [shards/compose.override.yml](shards/compose.override.yml), [shards/prometheus-scylla.yml](shards/prometheus-scylla.yml) |

**Your `ring/compose.yml` never changes.** Options 1, 2 and 4 change the nodes' command, and D-01 (check 1.01) wants
the ring file exactly as it is, so each of them is an *override*: a second compose file given after the first with
another `-f`. An override replaces a service's whole `command`, which is why each one repeats D-01's flags with its own
added; if your ring's command differs from the package's, change the override the same way. The overrides use the
ring's service names (`n1`, `n2`, `n3`) and its `RING_NET`, so they follow the ring if you moved it to another subnet.
Applying one restarts the three nodes at once (about 30 s with `--wait`, measured); your keyspaces and data stay.
Back to the plain ring:

    docker compose -f ring/compose.yml up -d --wait --remove-orphans

The `.example` files are examples, not deliverables: copy them to the deliverable's name and make them yours. Every
file you add carries your AI-disclosure line, except the two `.jsonl` files (JSON Lines has no comments). Stop every
Stretch stack before `itsmlab verify 7`: the checker brings up its own ring beside yours.

## 1. Vector search (D-21)

Never graded-critical: ScyllaDB's documentation says vector search is "available only in ScyllaDB Cloud". It works
on the lab's ring with a separate process, `vector-store`, that builds the index from the table's change log and
answers the nearest-neighbour part of a query; the node asks it at the address given by `--vector-store-primary-uri`.

    cp <package>/stretch/vector/compose.override.yml stretch/vector/
    docker compose -f ring/compose.yml -f stretch/vector/compose.override.yml up -d --wait
    docker compose -f ring/compose.yml -f stretch/vector/compose.override.yml exec n1 curl -s http://vector-store:6080/api/v1/info
    #   {"engine":"usearch-2.22.0","service":"vector-store","version":"1.11.0"}

Write `stretch/vector/vector.cql` (start from [vector.example.cql](vector/vector.example.cql): a table with a
`vector<float, N>` column, `CREATE CUSTOM INDEX ... USING 'vector_index'`, some rows), apply it, and wait until the
index says `SERVING`:

    docker compose -f ring/compose.yml -f stretch/vector/compose.override.yml exec -T n1 cqlsh < stretch/vector/vector.cql
    docker compose -f ring/compose.yml -f stretch/vector/compose.override.yml exec n1 curl -s http://vector-store:6080/api/v1/indexes
    #   [{"keyspace":"vec","index":"tickets_embedding_idx", ... ,"status":"SERVING","count":3,"build_progress":100.0}]
    docker compose -f ring/compose.yml exec n1 cqlsh -e "SELECT ticket_id, title FROM vec.tickets ORDER BY embedding ANN OF [0.9, 0.1, 0.0] LIMIT 2;"

`stretch/vector/transcript.md` holds that query and its rows, as cqlsh printed them - the checker reads it for
consistency with `vector.cql` (the table, the column, `ANN OF`). What was measured, so you recognise it:

- Asked too early, while the index still says `INITIALIZING`, the query fails with `Vector Store error: HTTP status
  503 Service Unavailable, message: Index vec.tickets_embedding_idx is not available yet as it is still being
  constructed`. A few rows take about a second.
- `LIMIT` is required with `ANN OF` (1 to 1000), and the answer always fills it: the last rows are simply the next
  nearest, however far.
- With `vector-store` stopped, every key lookup still works and `ANN OF` fails with `Vector Store service is
  unavailable`; started again, it rebuilds the index from the table (it keeps it in memory) and answered within 4 s.
- The keyspace of D-03 (tablets, RF 3) accepts a vector index, unlike a secondary index (option 3): it is not a view.
- `scylladb/vector-store:latest` is the old 1.5.1; pin 1.11.0 as the override does. vector-store takes about 20 MiB
  idle and 75-110 MiB with a small index.

## 2. Alternator (D-22)

Alternator is ScyllaDB's DynamoDB-compatible API: JSON over HTTP, one `POST` per call, the operation in the
`X-Amz-Target` header. It needs no client library - `curl` is enough - and on this ring no AWS keys either: request
signing is only checked when an operator turns `alternator_enforce_authorization` on, which the course's
`scylla.yaml` does not.

    cp <package>/stretch/alternator/compose.override.yml <package>/stretch/alternator/send.sh stretch/alternator/
    docker compose -f ring/compose.yml -f stretch/alternator/compose.override.yml up -d --wait
    curl -s http://127.0.0.1:8000/                                     # healthy: 127.0.0.1:8000
    curl -s http://127.0.0.1:8000/ -H 'X-Amz-Target: DynamoDB_20120810.ListTables' -d '{}'
    #   {"TableNames":[]}

Then the calls you want to make - at least a `CreateTable`, a `PutItem`, a `GetItem` and a `Query` - one per line of
`stretch/alternator/requests.jsonl`, each `{"target": "DynamoDB_20120810.<Operation>", "body": {...}}` (the body is
exactly what you would pass to `curl -d`); [requests.example.jsonl](alternator/requests.example.jsonl) is the shape.
One `curl` per line, the answers one per line:

    bash stretch/alternator/send.sh < stretch/alternator/requests.jsonl > stretch/alternator/responses.jsonl

`responses.jsonl` line *i* is the body of the answer to request *i*, as the server sent it: `{}` for a `PutItem`,
`{"Item": ...}` for a `GetItem`, `{"__type": "...#ConditionalCheckFailedException", ...}` for a condition that
failed - an error is an answer too. The checker starts Alternator on its own fresh ring with the same two options,
sends your requests in order, and compares its answers with yours as JSON, ignoring what a repeat cannot reproduce.
Measured by sending the same requests to two fresh rings, only these differ:

| operation | fields that differ between runs |
|---|---|
| `CreateTable` | `TableDescription.CreationDateTime`, `TableDescription.TableId` |
| `DescribeTable` | `Table.CreationDateTime`, `Table.TableId`, `Table.BillingModeSummary.LastUpdateToPayPerRequestDateTime` |
| `DeleteTable` | `TableDescription.TableId`, `TableDescription.BillingModeSummary.LastUpdateToPayPerRequestDateTime` |
| `DescribeEndpoints` | `Endpoints[].Address` - it echoes the address you called, so leave it out |

Everything else came back identical, including `Query` and `Scan` order. Make your file replayable: start from a table
that does not exist, read with `"ConsistentRead": true`, and end with `DeleteTable`, so sending it twice to your own
ring gives the same answers twice. One trap, measured: a table with `GlobalSecondaryIndexes` or
`LocalSecondaryIndexes` is refused on the one-rack ring (`GlobalSecondaryIndexes and LocalSecondaryIndexes on a table
using tablets require the number of racks in the cluster to be either 1 or 3`) - a DynamoDB index is a materialized
view underneath, as option 3 shows for CQL. `--alternator-write-isolation always` makes every write a lightweight
transaction (Paxos), which is what makes a `ConditionExpression` safe (ScyllaDB's Alternator documentation).

## 3. A secondary index is a materialized view (D-23)

Your keyspace of D-03 refuses an index on the one-rack ring:

    Materialized views and secondary indexes are not supported on the keyspace 'gh': The keyspace 'gh' is required
    to be RF-rack-valid. That condition is violated for DC 'datacenter1': RF=3 vs. rack count=1.

A tablets keyspace takes views only when, in each datacenter, the replication factor is 1 or the number of racks.
So `stretch/index.cql` creates a keyspace with `tablets = {'enabled': false}`, a copy of one of your tables in it (same
columns, same key) and an index on it - [index.example.cql](index.example.cql) is the skeleton, with `IF NOT EXISTS`
everywhere because the checker applies your file on its own ring and then looks for the index's view.
`stretch/index.md` shows `system_schema.views` before and after, as cqlsh printed it:

    docker compose -f ring/compose.yml exec n1 cqlsh -e "SELECT keyspace_name, view_name, base_table_name FROM system_schema.views;"
    docker compose -f ring/compose.yml exec -T n1 cqlsh < stretch/index.cql
    docker compose -f ring/compose.yml exec n1 cqlsh -e "SELECT keyspace_name, view_name, base_table_name FROM system_schema.views;"

Before: `(0 rows)`. After: one view, named after the index with `_index` appended, whose base table is yours. Show
its columns too (`SELECT column_name, kind, position, type FROM system_schema.columns WHERE keyspace_name = '...'
AND table_name = '<index>_index';`): the indexed column is its partition key, and your table's key follows as
clustering columns. Then say in `index.md` what that means for the column you chose. An index on `actor` is a table
partitioned by actor - measured: 1,200 rows of one actor spread over 300 bucketed partitions of the base table put a
1,200-row partition into the index's view, and after a flush `system.large_partitions` recorded the view, not the
table (D-12's conviction, for a table you never created). To watch it on your ring, after applying the file:
`./itsmlab.sh load 7 --keyspace-from stretch/index.cql` loads the practice slice into the copy (B as for the draft:
`lab7_ai_draft.buckets` when your front matter has it, else a `-- buckets: <B>` comment above the table; `load 7`
prints which), and `./itsmlab.sh guardrails 7 --keyspace <the copy's keyspace>` reads the index's view with its table
and names it under `convicted:` when a partition of it is too large.

## 4. Shard per core (D-24)

ScyllaDB runs one shard per core, each with its own memory and its own share of the data, and every metric it
exports on port 9180 carries a `shard` label. The lab's ring runs one shard per node, so the label has one value;
the recipe starts n3 with `--smp 2` and puts Lab 3's Prometheus image beside the ring to scrape all three.

**Do it on a throwaway ring.** Raising a node from one shard to two works with data in it, but going back does not:
n3 started again with `--smp 1` refuses to start, for good (`Detected a tablet with invalid replica shard, reducing
shard count with tablet-enabled tables is not yet supported. Replace the node instead.`, measured). So stop your ring
(it keeps its data), run a second one under another project name and subnet, and remove it afterwards:

    docker compose -f ring/compose.yml stop
    export RING_NET=172.28.71 RING_CQL_PORT=19042               # PowerShell: $env:RING_NET="172.28.71"; ...
    docker compose -p itsm-lab7-shards -f ring/compose.yml -f stretch/shards/compose.override.yml up -d --wait
    #   open http://127.0.0.1:9091 (Status > Target health: n1:9180, n2:9180, n3:9180 up), then the query below
    docker compose -p itsm-lab7-shards -f ring/compose.yml -f stretch/shards/compose.override.yml down -v
    unset RING_NET RING_CQL_PORT
    docker compose -f ring/compose.yml start                     # three UN again after about 15 s

A query that shows the label per node - one series per (node, shard) pair:

    group by (instance, shard) (scylla_reactor_utilization)

Measured: `{instance="n1:9180", shard="0"}`, `{instance="n2:9180", shard="0"}`, `{instance="n3:9180", shard="0"}`,
`{instance="n3:9180", shard="1"}`. `stretch/shards.md` holds your query and its result as Prometheus printed it (the
table view, or `curl -s -G http://127.0.0.1:9091/api/v1/query --data-urlencode 'query=...'`), names the node you gave
two shards, and says what you read in it. Worth a look while you are there: `scylla_memory_total_memory` - `--memory
1G` is the node's total, so each of n3's two shards gets half of what n1's one shard has.

The recipe's Prometheus is `prom/prometheus:v3.15.0` with the scrape job inline. To use Lab 3's own Prometheus
instead, [shards/prometheus-scylla.yml](shards/prometheus-scylla.yml) is the job to paste into its configuration,
with what it needs to reach the ring's network.
