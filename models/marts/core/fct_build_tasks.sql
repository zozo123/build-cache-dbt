-- Task-grain fact: the consumption contract for the semantic layer.
-- One row per build task, denormalized with build + agent dimensions and
-- pre-computed 0/1 helper columns so MetricFlow measures are simple SUMs.
with tasks as (
    select * from {{ ref('stg_build_tasks') }}
),

builds as (
    select * from {{ ref('stg_builds') }}
),

agents as (
    select * from {{ ref('dim_agents') }}
)

select
    t.task_id,
    t.build_id,
    t.agent_id,
    -- build dimensions
    b.tenant,
    b.project,
    b.build_type,
    b.build_date,
    b.started_at,
    -- agent dimensions
    a.region,
    a.agent_class,
    -- task attributes
    t.task_kind,
    t.cache_status,
    t.is_cacheable,
    t.executed_remotely,
    -- additive measure helpers (0/1) — keep semantic measures as plain SUMs
    1                                                    as task_count,
    case when t.cache_status = 'hit'  then 1 else 0 end  as is_cache_hit,
    case when t.cache_status = 'miss' then 1 else 0 end  as is_cache_miss,
    case when t.is_cacheable          then 1 else 0 end  as is_cacheable_int,
    case when t.executed_remotely     then 1 else 0 end  as is_remote,
    t.cpu_seconds,
    t.cpu_seconds_saved,
    t.bytes_served
from tasks t
inner join builds b on t.build_id = b.build_id
left join agents a on t.agent_id = a.agent_id
