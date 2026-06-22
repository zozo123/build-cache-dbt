-- Business invariant: a build can never have more cache hits than cacheable
-- tasks, and the hit rate must fall in [0, 1]. Any row returned is a failure.
select
    build_id,
    cache_hits,
    cacheable_tasks,
    cache_hit_rate
from {{ ref('fct_builds') }}
where cache_hits > cacheable_tasks
   or cache_hit_rate < 0
   or cache_hit_rate > 1
