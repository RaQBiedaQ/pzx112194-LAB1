<!-- ai-generated: 100% - Claude Code (Opus 5.5) wrote this prompt from the course's Lab 7 design; the lecturer reviews it -->
# The prompt for the AI draft (DATA-SPEC.md D-15)

Give an assistant the text between the two lines below, as it stands, as the **first message of a new
conversation**: nothing before it, no files, no follow-up. Its first answer is your draft. Save the CQL of that
answer as `db/ai-model-proposal.cql`, verbatim - the statements and comments exactly as it wrote them; if it used a
Markdown code block, what is inside the block - with no header of yours and nothing corrected (HANDOUT.md, step 2).
Then the database judges it (D-16), and `EVIDENCE.md` records the verdict with the tool, its model and its version,
and under `buckets` the B the answer gave for each table that uses a `bucket` column (1 for a table where it gave none).

Every path reaches the same grade: the verdict either way scores the same. Without AI, copy
`db/instructor-hot-partition.cql` to `db/ai-model-proposal.cql` instead (`source: instructor`).

The prompt is the course's and the same for everyone: it states the rules the database will apply, and nothing
about how to meet them. Do not edit it; a draft answered to another prompt is not the draft of D-15.

---

I need a ScyllaDB schema. Answer with the CQL only: the statements that create the keyspace and the three tables
below, and nothing else.

**The cluster.** ScyllaDB 2026.3, three nodes in one datacenter (`datacenter1`) and one rack. Create one keyspace,
`gh`, with `NetworkTopologyStrategy` and replication factor 3. Tablets are enabled for new keyspaces (the default)
and stay enabled.

**The data.**

- GitHub's public event stream, as GH Archive publishes it, loaded in windows of 15 minutes. Each event has an
  `event_id` (a decimal number, unique per event), a `type` (such as `PushEvent`), an `actor` (the GitHub login that
  caused it), a `repo` (`owner/name`), an `org` (an organisation login, or null) and `created_at` (a UTC timestamp,
  to the second).
- A window holds at most 70,000 events, at most 12,000 events of a single actor and at most 1,500 events of a single
  repository, all within one UTC day.
- A service desk's ticket events: for each ticket, one event for each lifecycle phase it has reached (`created`,
  `acknowledged`, `resolved`, `closed`), with the instant it happened, the ticket's priority, and the ticket's state
  at that instant.

**The columns.** A loader fills the tables by column name and refuses a table with any column not in this list. Use
only these names, with these types:

- `event_id`: `text` or `bigint`
- `type`, `actor`, `repo`, `org`: `text` (`org` may be null)
- `created_at`: `timestamp`
- `day`: `date`, the UTC date of `created_at`
- `hour`: `int`, 0-23, the UTC hour of `created_at`
- `minute`: `int`, 0-59, the minute of `created_at`
- `bucket`: `int`, `event_id mod B`, where B is a number of buckets from 1 to 100, chosen for each table; if a
  table uses `bucket`, state its B in a comment line just above that table's `CREATE TABLE`: `-- buckets: <B>`

For the ticket table only: `ticket_id` (`text` or `uuid`), `at` (`timestamp`), `phase` (`text`), `priority`
(`text`), `state` (`text`), `day` (`date`, the UTC date of `at`).

**The tables and their queries.** Each query is a single `SELECT` on its own table, with no `ALLOW FILTERING` and no
`TOKEN()`. No event may overwrite another.

1. `events_by_repo`: the `event_id` of every event of one repository whose `created_at` lies in `[from, to)`, where
   `to - from` is at most 15 minutes and both lie in the same UTC day.
2. `events_by_actor`: the `event_id` of every event of one actor whose `created_at` lies in such a window.
3. `events_by_ticket`: `at` and `phase` of every event of one ticket.

**How it will be judged.** The data is loaded, every node is flushed, and the database's large-data tables are
read. Its thresholds are 1,000 rows per partition, 1 MB per partition, per row and per cell, and 1,000 elements per
collection. A table with a partition, a row or a cell over a threshold fails.

Answer with the CQL only.

---
