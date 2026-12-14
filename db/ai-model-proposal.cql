CREATE KEYSPACE gh
WITH replication = {'class': 'NetworkTopologyStrategy', 'datacenter1': 3}
AND tablets = {'enabled': true};

-- buckets: 31
CREATE TABLE gh.events_by_repo (
    repo text,
    day date,
    hour int,
    bucket int,
    created_at timestamp,
    event_id bigint,
    PRIMARY KEY ((repo, day, hour, bucket), created_at, event_id)
);

-- buckets: 97
CREATE TABLE gh.events_by_actor (
    actor text,
    day date,
    hour int,
    bucket int,
    created_at timestamp,
    event_id bigint,
    PRIMARY KEY ((actor, day, hour, bucket), created_at, event_id)
);

CREATE TABLE gh.events_by_ticket (
    ticket_id text,
    phase text,
    at timestamp,
    priority text,
    state text,
    day date,
    PRIMARY KEY ((ticket_id), phase)
);
