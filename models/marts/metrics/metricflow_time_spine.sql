-- Daily time spine required by the MetricFlow semantic layer.
-- Built with DuckDB's native generate_series — no package dependency, so the
-- project never needs `dbt deps` (see docs/adr/0001-where-to-run-dbt.md).
select cast(d as date) as date_day
from unnest(
    generate_series(
        timestamp '2025-01-01',
        timestamp '2027-01-01',
        interval '1 day'
    )
) as t(d)
