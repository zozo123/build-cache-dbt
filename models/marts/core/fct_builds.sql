-- Build-grain fact: one row per build, rolling up its tasks. The build-level
-- data mart used for build-duration analysis and per-build cache efficiency.
with tasks as (
    select * from {{ ref('fct_build_tasks') }}
),

builds as (
    select * from {{ ref('stg_builds') }}
),

task_rollup as (
    select
        build_id,
        cast(sum(task_count)        as bigint) as total_tasks,
        cast(sum(is_cache_hit)      as bigint) as cache_hits,
        cast(sum(is_cache_miss)     as bigint) as cache_misses,
        cast(sum(is_cacheable_int)  as bigint) as cacheable_tasks,
        cast(sum(is_remote)         as bigint) as remote_tasks,
        cast(sum(cpu_seconds)       as double) as cpu_seconds,
        cast(sum(cpu_seconds_saved) as double) as cpu_seconds_saved,
        cast(sum(bytes_served)      as bigint) as bytes_served,
        cast(count(distinct agent_id) as bigint) as active_agents
    from tasks
    group by 1
)

select
    b.build_id,
    b.tenant,
    b.project,
    b.build_type,
    b.build_date,
    b.started_at,
    b.ib_version,
    b.duration_seconds,
    r.total_tasks,
    r.cache_hits,
    r.cache_misses,
    r.cacheable_tasks,
    r.remote_tasks,
    r.cpu_seconds,
    r.cpu_seconds_saved,
    r.bytes_served,
    r.active_agents,
    -- per-build cache hit rate (guard divide-by-zero)
    cast(
        case
            when r.cacheable_tasks > 0
            then round(r.cache_hits * 1.0 / r.cacheable_tasks, 4)
            else null
        end as double
    ) as cache_hit_rate
from builds b
inner join task_rollup r on b.build_id = r.build_id
