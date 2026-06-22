# build-cache-dbt

A small, **self-contained, end-to-end dbt project** that models distributed
build-cache / build-monitor telemetry (Incredibuild-style) into a governed data
mart with a **MetricFlow semantic layer** — and documents the right way to run
dbt e2e when AI agents are doing the work.

It runs on **DuckDB with zero credentials** (`dbt build` works on a clean
checkout), and the same models port to Snowflake / BigQuery / ClickHouse by
swapping the adapter in `profiles.yml`. Nothing is fabricated about the
lifecycle: sources → staging → marts → contracts → tests → semantic layer → CI.

> **The proposition (see [ADR 0001](docs/adr/0001-where-to-run-dbt.md)):**
> dbt **authoring** — editing files and opening PRs — is safely confined by
> *git branch + least-privilege DB role + CI*. dbt **execution** warrants an
> ephemeral, egress-controlled sandbox *precisely when the agent can run
> code-with-credentials*: macros, pre/post hooks, `on-run-start/end`,
> `run-operation`, Python models, `dbt deps`, or arbitrary shell/network.
> Match the unit of confinement to the agent's blast radius.

## Quickstart

```bash
# 1. install (Python 3.11–3.13)
uv venv --python 3.13 .venv && . .venv/bin/activate
uv pip install -r requirements.txt

# 2. generate the synthetic seed data (deterministic)
python scripts/generate_seeds.py

# 3. build + test everything on DuckDB (seed first: staging reads via source(),
#    which dbt cannot auto-order after the seed that fills it)
export DBT_PROFILES_DIR=$PWD
dbt seed && dbt build --exclude resource_type:seed

# 4. query the headline KPI through the semantic layer
dbt parse
mf query --metrics cache_hit_rate --group-by metric_time__month
```

Or just: `make build`.

## What it models

Distributed builds fan compile/link/codegen **tasks** out to **agents**
(helper machines); each task is either served from the **build cache** (a hit)
or rebuilt (a miss). The grain that carries the cache facts is the task.

```
seeds (raw)                staging (views)            marts (tables)
─────────────              ───────────────            ─────────────────────────
seed_agents       ─►  stg_agents       ─►  dim_agents
seed_builds       ─►  stg_builds       ─┐
seed_build_tasks  ─►  stg_build_tasks  ─┴► fct_build_tasks  (task grain, semantic)
                                          fct_builds        (build grain, contract-enforced)
                                                  │
                                                  ▼
                                          semantic layer (MetricFlow)
                                          KPI: cache_hit_rate  + 9 supporting metrics
```

## The data mart: 10 measures + a KPI

The semantic model (`models/marts/metrics/semantic_models.yml`) exposes **10
governed measures**; metrics (`metrics.yml`) compose them. The **headline KPI**
is the build cache hit rate.

| # | Measure | Meaning |
|---|---------|---------|
| 1 | `task_count` | Number of build tasks |
| 2 | `cache_hits` | Tasks served from cache |
| 3 | `cache_misses` | Cacheable tasks that missed and were rebuilt |
| 4 | `cacheable_tasks` | Tasks eligible for caching (KPI denominator) |
| 5 | `remote_tasks` | Tasks distributed to remote helpers |
| 6 | `cpu_seconds` | Actual CPU seconds consumed |
| 7 | `cpu_seconds_saved` | CPU seconds avoided by cache hits |
| 8 | `bytes_served` | Bytes served from cache |
| 9 | `build_count` | Distinct builds |
| 10 | `active_agents` | Distinct agents that executed tasks |

| KPI / metric | Type | Definition |
|--------------|------|------------|
| **`cache_hit_rate`** (KPI) | ratio | `cache_hits / cacheable_tasks` |
| `remote_execution_rate` | ratio | `remote_tasks / task_count` |
| `cpu_hours_saved` | derived | `cpu_seconds_saved / 3600` |
| `cpu_efficiency` | derived | `saved / (consumed + saved)` |
| `gb_served_from_cache` | derived | `bytes_served / 1e9` |

All metrics are sliceable by `tenant`, `project`, `build_type`, `region`,
`agent_class`, `task_kind`, and time (`metric_time`).

## Layout

```
models/staging/        1:1 cleaned views over sources (no business logic)
models/marts/core/     dim_agents, fct_build_tasks, fct_builds (+ enforced contract)
models/marts/metrics/  MetricFlow semantic model, metrics, time spine
tests/                 singular business-invariant test
scripts/               deterministic seed generator
docs/adr/              ADR 0001 — where to run dbt + agent confinement
.github/workflows/     CI: dbt build on DuckDB + agent-guardrail check
```

## Porting to a real warehouse

The SQL is adapter-agnostic. Point `profiles.yml` at Snowflake/BigQuery/
ClickHouse, replace the seeds with real `sources`, and the staging → marts →
semantic layer DAG is unchanged. See the ADR for the per-environment
least-privilege role and Slim-CI model.

## License

[Apache 2.0](LICENSE).
