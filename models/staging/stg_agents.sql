-- 1:1 cleaned view over raw agents. Rename + cast only; no business logic.
with source as (
    select * from {{ source('build_monitor', 'seed_agents') }}
)

select
    agent_id,
    region,
    cast(cores as integer)        as cores,
    cast(is_cloud as boolean)     as is_cloud,
    cast(created_at as timestamp) as created_at
from source
