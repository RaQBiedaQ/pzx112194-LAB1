---
lab7_ai_draft:
  source: ai
  tool: "Claude Sonnet 5.5 (a fresh sub-agent with no context, in a Claude Cowork session), 2026-12-14"
  verdict: confirmed
  slice: practice
  slice_sha256: fd55ad9aaebfb382484d237f4bd49165ab0fcc35b466052f3db4cd7bb586c901
  scylla_yaml_sha256: 5806b13274cf2500f400e389d3280996e4797d7a83131a08925d5a6522f92766
  buckets: {events_by_repo: 31, events_by_actor: 97}
  reason: "replay on the practice slice: all 4 statements applied, 0 refused; both GH tables loaded (bucket = event_id mod 31 and mod 97); guardrails 7 recorded 0 large partitions, rows or cells on n1, n2 and n3, so no draft table was convicted"
lab7_stress:
  image: scylladb/cassandra-stress:3.21.1
  command: "write n=60000 cl=QUORUM -schema replication(strategy=NetworkTopologyStrategy,replication_factor=3) -rate threads=32 fixed=2000/s -node 172.28.70.11 -mode native cql3"
  op_rate: 1945
  p99_ms: 0.5
  p999_ms: 1.3
  max_ms: 6.0
---
<!-- ai-generated: 60% - Claude wrote the prose from the transcripts the student ran on the ring; the commands, outputs and numbers are the database's -->

# Lab 7 evidence

## AI draft

I gave a fresh assistant with no context exactly the text of ai/PROMPT.md and kept its first answer verbatim in db/ai-model-proposal.cql. It proposed two query-first tables, events_by_repo with the partition key (repo, day, hour, bucket) and events_by_actor with the same key on actor, plus a ticket table with the partition key ticket_id. It also chose its own bucket counts in comments: 31 for the repo table and 97 for the actor table. I replayed it on my own ring with the course scylla.yaml and the practice slice: the database accepted all 4 statements, loaded 66,249 rows into each GitHub table with bucket = event_id mod 31 and mod 97, and after the flush of all three nodes recorded nothing in large_partitions, large_rows or large_cells. The verdict is therefore confirmed. The draft survives because of its buckets: the practice slice lies inside one hour, so the hour in the key splits nothing there, but 97 buckets cut the 10,792 rows of the largest actor into about 111 rows per partition, and 31 buckets cut the 521 events of the largest repository into about 17, far below the 1,000-row threshold. What I did not take over is the margin itself. With 31 buckets on a repository (at most 1,500 events) a partition would hold about 48 rows, and 97 buckets on an actor give about 111 rows per partition, which is more spreading than needed, and every query has to read all the buckets (IN with 31 or 97 values), so the cost lands on the reader. I also changed the ticket table, whose key (ticket_id, phase) leaves one row per phase and drops the ordering by time, which the endpoint of my svcdesk needs. My own model in db/schema.cql keeps the idea (query-first, bucketed) but sizes the buckets to the bounds in the specification (4 for repositories, 32 for actors), so the reader fans out to far fewer partitions. The ticket table was skipped by the loader because the practice slice has no tickets, which is expected and not a refusal.

## Guardrails

The instructor schema (db/instructor-hot-partition.cql) keys events_by_actor by the actor alone. I loaded the practice slice into it, and before the flush the database had recorded nothing, because the large-data tables are written only when an SSTable is written:

```
cqlsh> SELECT keyspace_name, table_name, partition_key, rows, partition_size FROM system.large_partitions WHERE keyspace_name = 'instructor' AND table_name = 'events_by_actor';

 keyspace_name | table_name | partition_key | rows | partition_size
---------------+------------+---------------+------+----------------

(0 rows)
```

After `itsmlab guardrails 7 --keyspace instructor` flushed all three nodes:

```
n1 (172.28.70.11): 1 record(s)
  instructor.events_by_actor        large_partitions  partition 'github-actions[bot]' 10792 rows 714118 bytes
n2 (172.28.70.12): 1 record(s)
  instructor.events_by_actor        large_partitions  partition 'github-actions[bot]' 10792 rows 714118 bytes
n3 (172.28.70.13): 1 record(s)
  instructor.events_by_actor        large_partitions  partition 'github-actions[bot]' 10792 rows 714118 bytes
convicted:     instructor.events_by_actor
not convicted: instructor.events_by_repo
```

and the same query on n1:

```
 keyspace_name | table_name      | partition_key       | rows  | partition_size
---------------+-----------------+---------------------+-------+----------------
    instructor | events_by_actor | github-actions[bot] | 10792 |         714118

(1 rows)
```

The partition of one bot holds 10,792 rows, more than ten times the threshold of 1,000 rows per partition, so the database convicts it on every node (replication factor 3 means each node holds a copy). Its size, 714,118 bytes, is below the 1 MB size threshold, so the row count alone convicts it; only after the flush is there anything to read, which is why the first query returned no rows. The instructor events_by_repo is not convicted because the largest repository in the slice has 521 events.

## Model

The three questions are fixed, so I wrote the queries first and the tables after them. repo_events: the events of one repository in a window of at most 15 minutes, `SELECT event_id FROM gh.events_by_repo WHERE repo = :repo AND day = :day AND bucket IN :buckets AND created_at >= :from_ts AND created_at < :to_ts`. actor_events: the same for one actor on events_by_actor. ticket_events: `SELECT at, phase FROM gh.events_by_ticket WHERE ticket_id = :ticket_id`. Each table has exactly the key its query names in full: the partition key (repo, day, bucket) or (actor, day, bucket), and the clustering columns (created_at, event_id), so the window is a range on the first clustering column and needs no ALLOW FILTERING, while event_id keeps two events of the same instant apart (D-11). events_by_ticket has the partition key ticket_id and the clustering columns (at, phase), so a ticket's events come back ordered by time and no event overwrites another.

The arithmetic is done against the bounds of D-05 for the withheld slice, not against the practice slice: at most 12,000 events of one actor and 1,500 of one repository, against the threshold of 1,000 rows per partition. A bucket is event_id mod B, so a partition of n events holds about n/B rows with a spread of about the square root of n/B.

| table | worst case n | buckets B | rows per partition | about 3 sigma above | threshold |
|---|---|---|---|---|---|
| events_by_actor | 12,000 | 32 | 375 | 375 + 3 x 19 = 432 | 1,000 |
| events_by_repo | 1,500 | 4 | 375 | 375 + 3 x 19 = 432 | 1,000 |
| events_by_ticket | at most 4 events per ticket | none | at most 4 | 4 | 1,000 |

I chose B so that the worst partition of the bound sits at about 375 rows, well under half the threshold, and not at 1,000 divided by n, which would leave no margin for the spread. On the practice slice the measured result agrees: the largest actor (10,792 events) falls into 32 partitions of about 337 rows, and guardrails 7 recorded nothing on any node. The repository table needs far fewer buckets than the actor table because its worst case is eight times smaller. Both sizes stay far below one megabyte per partition (the actor bot held 714,118 bytes in one piece in the instructor schema), and the rows and cells are small, so only the row count matters here.

The day in the partition key does not help inside one slice, because the graded slice covers one UTC day, so every row of one actor lies in the same (actor, day) pair, and only the bucket divides it. The day bounds the growth over time in a real deployment: a bot that posts every day gets a new set of partitions each day instead of one partition that grows for ever. The hour that the assistant added is not in my key for the same reason, since a window of 15 minutes already lies inside one hour or crosses at most one boundary, and each extra key column the reader must name is one more IN to write. The price of the buckets falls on the reader: a window query has to name all of them, `bucket IN :buckets`, so one actor_events query reads 32 partitions and one repo_events query reads 4, which is also why I did not take the larger counts of the draft (31 and 97) for these bounds. ScyllaDB refuses more than 100 values in such an IN, and a smaller B is both cheaper to read and sufficient. The ticket table pays nothing, because the ticket id already names one small partition.

## CAP

I stopped two of the three nodes and asked the surviving node n1 three things. The query is my actor_events query from db/model.yaml with values in place of the markers (the only addition is LIMIT 5, to keep the transcript short).

```
PS> docker compose -f ring/compose.yml stop n2 n3
 Container itsm-lab7-n3-1 Stopped
 Container itsm-lab7-n2-1 Stopped
PS> docker compose -f ring/compose.yml exec n1 nodetool status
UN 172.28.70.11 8.85 MiB 256    ?    5b09a199-6308-4051-94af-fee622382b30 rack1
DN 172.28.70.12 8.87 MiB 256    ?    8738336d-35f3-426f-9ee8-82781bbfa1a9 rack1
DN 172.28.70.13 8.85 MiB 256    ?    5ba9473f-c247-4722-9918-ae8d9becb21c rack1
```

Read at consistency ONE, then QUORUM:

```
cqlsh> CONSISTENCY ONE; SELECT event_id FROM gh.events_by_actor WHERE actor = 'github-actions[bot]' AND day = '2025-01-15' AND bucket IN (0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31) AND created_at >= '2025-01-15 15:00:00+0000' AND created_at < '2025-01-15 15:15:00+0000' LIMIT 5;
Consistency level set to ONE.

 event_id
-------------
 45588054816
 45588059424
 45588061280
 45588061728
 45588069056

(5 rows)

cqlsh> CONSISTENCY QUORUM; (the same SELECT)
Consistency level set to QUORUM.
NoHostAvailable: ('Unable to complete the operation against any hosts', {<Host: 172.28.70.11:9042 datacenter1>: Unavailable('Error from server: code=1000 [Unavailable exception] message="Cannot achieve consistency level for cl QUORUM. Requires 2, alive 1" info={'consistency': 'QUORUM', 'required_replicas': 2, 'alive_replicas': 1}')})
```

A schema change with the same two nodes down (cqlsh --request-timeout=90, so that the server's own answer arrives before the client gives up):

```
PS> docker compose -f ring/compose.yml exec n1 cqlsh --request-timeout=90 -e "CREATE TABLE gh.cap_probe (id int PRIMARY KEY);"
NoHostAvailable: ... <Error from server: code=0000 [Server error] message="group [a274f900-f7cc-11f1-a504-86853f4a92c4] raft operation [read_barrier] timed out, there is no raft quorum, total voters count 3, alive voters count 1, dead voters [5ba9473f-c247-4722-9918-ae8d9becb21c,8738336d-35f3-426f-9ee8-82781bbfa1a9]">
```

Then I started n2 and n3 again and waited until the ring was whole:

```
PS> docker compose -f ring/compose.yml start n2 n3
PS> docker compose -f ring/compose.yml exec n1 nodetool status
UN 172.28.70.11 8.85 MiB 256    ?    5b09a199-6308-4051-94af-fee622382b30 rack1
UN 172.28.70.12 8.92 MiB 256    ?    8738336d-35f3-426f-9ee8-82781bbfa1a9 rack1
UN 172.28.70.13 8.89 MiB 256    ?    5ba9473f-c247-4722-9918-ae8d9becb21c rack1
```

What this shows: with replication factor 3 the data is available as long as the consistency level can be met. ONE needs a single replica, so the data in this table (every partition has a replica on n1) stayed readable, and QUORUM needs two of three, so the same read was refused with an explicit Unavailable instead of returning possibly stale rows. That is the choice of availability over consistency for reads, which I make per query. Changes of the schema work the other way: they go through a Raft group of all three nodes and need a majority, so with one node alive the cluster refused to change the schema (after about a minute: there is no raft quorum) and preferred consistency over availability. For my service this means that reads of events can run at ONE when a stale row is tolerable and at QUORUM when it is not, while schema changes must wait for two of three nodes.

## Stress

I ran cassandra-stress as a sibling container on the ring network (`docker run --rm --network itsm-lab7_ring scylladb/cassandra-stress:3.21.1 write n=60000 cl=QUORUM -schema "replication(strategy=NetworkTopologyStrategy,replication_factor=3)" -rate threads=32 fixed=2000/s -node 172.28.70.11 -mode native cql3`). It wrote 60,000 rows (30 seconds at the fixed rate of 2,000 operations a second) at consistency QUORUM into a keyspace with replication factor 3. The summary:

```
Op rate                   :    1,945 op/s  [WRITE: 1,945 op/s]
Latency mean              :    0.4 ms [WRITE: 0.4 ms]
Latency median            :    0.4 ms [WRITE: 0.4 ms]
Latency 95th percentile   :    0.5 ms [WRITE: 0.5 ms]
Latency 99th percentile   :    0.5 ms [WRITE: 0.5 ms]
Latency 99.9th percentile :    1.3 ms [WRITE: 1.3 ms]
Latency max               :    6.0 ms [WRITE: 6.0 ms]
Total partitions          :     60,000 [WRITE: 60,000]
Total errors              :          0 [WRITE: 0]
Total operation time      : 00:00:30
```

The measured rate of 1,945 operations a second is within 10% of the 2,000 asked for, so the ring was not saturated and the latencies describe a ring that keeps up, not one that is queueing. The p99 and the maximum differ by a factor of twelve (0.5 ms against 6.0 ms) because they answer different questions. The 99th percentile says that 99 of 100 writes finished in 0.5 ms, so it is the latency of the typical write, and one write in 100 is slower than that. The maximum is the single slowest of the 60,000 writes, so it measures one rare event and not the behaviour of the system. The per-second lines show where it came from: in 29 of the 31 seconds the maximum was 0.7 to 2.0 ms, and in the 24th second the 99th percentile rose to 1.4 ms and the maximum to 6.0 ms. A QUORUM write waits for the second slowest of three replicas, and one hiccup on any node (a memtable flush, a compaction step, or the Docker virtual machine on a laptop giving the CPU to something else) delays the few writes that were in flight at that moment, while everything else continues at 0.4 ms. That is why a service level objective should be written on a percentile and not on the maximum, and why the maximum is still worth reading: it shows the size of the stalls the percentile hides.
