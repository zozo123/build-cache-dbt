-- Agent dimension: one row per helper machine.
with agents as (
    select * from {{ ref('stg_agents') }}
)

select
    agent_id,
    region,
    cores,
    is_cloud,
    case when is_cloud then 'cloud' else 'on_prem' end as agent_class,
    created_at
from agents
