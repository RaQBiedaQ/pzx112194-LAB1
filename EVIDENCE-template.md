---
lab7_ai_draft:
  source: ai                # ai | instructor  (instructor = the no-AI path: db/instructor-hot-partition.cql is your draft)
  tool: ""                  # TODO: the assistant, its model and version, where you used it, the date (required with ai; delete with instructor)
  verdict: TODO             # confirmed | refuted - the database's, on the practice slice (DATA-SPEC.md D-16)
  slice: practice
  slice_sha256: TODO        # the practice slice's: `gunzip -c data/practice.jsonl.gz | sha256sum` (DATA-SPEC.md section 9)
  scylla_yaml_sha256: TODO  # `sha256sum scylla/scylla.yaml`: the course's file, which the replay uses
  reason: "TODO: one line - the statement refused, the table not loaded, or the table convicted, on which node; or: nothing recorded for any table"
lab7_stress:
  image: scylladb/cassandra-stress:3.21.1
  command: "TODO: the whole command after the image name, as you ran it"
  op_rate: TODO             # op/s: the summary's "Op rate"
  p99_ms: TODO              # "Latency 99th percentile", in ms
  p999_ms: TODO             # "Latency 99.9th percentile", in ms
  max_ms: TODO              # "Latency max", in ms
---
<!-- ai-generated: ??% - TODO replace ?? with a number and say in one line how this file was written -->

# Lab 7 evidence

Copy this file to `EVIDENCE.md` at your repository root and replace every `TODO`. The rules are D-15 to D-20 in
DATA-SPEC.md; the checks are `L7-CORE-4.01` to `4.05`. The checker reads the front matter, finds the database's
strings in the transcripts, and counts the length of `## Model` and `## AI draft` (at least 400 characters each);
the lecturer reads the prose. A section runs to the next line that begins with `## `: keep transcripts inside code
blocks, as below, and give no line of yours that prefix. Name no person's GitHub login in what you paste (HANDOUT.md,
"Where the data comes from"). Delete these instructions when you write the file.

## AI draft

TODO, at least 400 characters. The draft in a few sentences - its keyspace, and each table's partition key and
clustering columns. What the database said, with its own output: the statement it refused and its message, the table
the loader could not fill and why, or the partition it recorded, with its rows and the node - or that it recorded
nothing for any table after every node was flushed. The verdict in one sentence. Then: would D-05's bounds (12,000
events of one actor, 1,500 of one repository) have changed it, and what you kept of the draft in your own model.

```
TODO: the output of `./itsmlab.sh guardrails 7 --keyspace <the draft's keyspace>`, or the ring's refusal, as it came
```

## Guardrails

The instructor's schema convicted on your ring (D-17): the command and the output of `system.large_partitions` on one
node, after loading the practice slice and flushing every node, with the row for `github-actions[bot]` and its row
count.

```
TODO: the command and its output, as they came
```

TODO: two or three sentences. What the same query answered before the flush, and why; why every node lists the
partition; what the row count counts.

## Model

TODO, at least 400 characters. The three queries first, as in `db/model.yaml`. Then each table's primary key: why it
answers its query without `ALLOW FILTERING`, and why no two events share a row. Then the arithmetic, next to each
claim, against D-05's bounds and not the practice slice's numbers: B, the rows per bucket on average and their
spread, how far the largest bucket stays from 1,000 rows. What the day bucket does and does not do. What a bucket
costs a reader. `events_by_ticket`'s key, and why it needs no bucket.

| table | partition key | clustering columns | B | rows per partition at D-05's bound | against 1,000 |
|---|---|---|---|---|---|
| `events_by_repo` | TODO | TODO | TODO | TODO | TODO |
| `events_by_actor` | TODO | TODO | TODO | TODO | TODO |
| `events_by_ticket` | TODO | TODO | TODO | TODO | TODO |

## CAP

The transcript (D-18), commands and output as they came: `docker compose stop` of two nodes; `nodetool status`; your
`actor_events` at `CONSISTENCY ONE` with its rows; the same at `CONSISTENCY QUORUM`, refused; `cqlsh
--request-timeout=90` with a `CREATE TABLE`, refused with the Raft message; the nodes started; `nodetool status` with
three `UN`.

```
TODO: the transcript
```

TODO: why `ONE` served and `QUORUM` did not - how many replicas each needs, and how many were alive; why the
schema change waited a minute and what it waited for; what the two answers say about the data plane and the control
plane of your ring.

## Stress

The command and the tool's summary lines as printed (D-19), from `Results:` to `Latency max`.

```
TODO: the command and the summary lines
```

TODO: why your p99 and your maximum differ - with your numbers, and what the slowest few writes of the run waited
for; what `-rate fixed=` measures that the tool's default would not; and what `cl=QUORUM` on replication factor 3
asks of the ring for every write.
