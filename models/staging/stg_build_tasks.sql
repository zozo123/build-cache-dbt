-- 1:1 cleaned view over raw build tasks. This is the cache grain: one row per
-- task carries the hit/miss, remote-execution, cpu and bytes facts.
with source as (
    select * from {{ source('build_monitor', 'seed_build_tasks') }}
)

select
    task_id,
    build_id,
    agent_id,
    task_kind,
    cast(is_cacheable as boolean)       as is_cacheable,
    cache_status,                                   -- hit | miss | skip
    cast(executed_remotely as boolean)  as executed_remotely,
    cast(cpu_seconds as double)         as cpu_seconds,
    cast(cpu_seconds_saved as double)   as cpu_seconds_saved,
    cast(bytes_served as bigint)        as bytes_served
from source
