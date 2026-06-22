-- 1:1 cleaned view over raw builds.
with source as (
    select * from {{ source('build_monitor', 'seed_builds') }}
)

select
    build_id,
    tenant,
    project,
    build_type,
    cast(started_at as timestamp)        as started_at,
    cast(started_at as date)             as build_date,
    cast(duration_seconds as double)     as duration_seconds,
    cast(task_count as integer)          as task_count,
    ib_version
from source
