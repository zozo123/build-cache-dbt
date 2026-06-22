# Contributing

Thanks for contributing! This project doubles as a reference for **running dbt
end-to-end safely with AI agents** — so the contribution rules mirror
[ADR 0001](docs/adr/0001-where-to-run-dbt.md).

## Workflow

1. Branch from `main` (`feat/…`, `fix/…`, `docs/…`).
2. Make the change. Keep models in the right layer: staging is 1:1 with sources
   (no joins/business logic); business logic lives in marts.
3. Run the full pipeline locally — it must be green:
   ```bash
   make build      # seeds + run + tests + contracts
   make kpi        # semantic layer resolves the KPI
   ```
4. Open a PR. CI runs `dbt build` on DuckDB and an **agent-guardrail** check.

## The agent-guardrail (read before adding macros/hooks/Python/packages)

Per the ADR, *authoring* is low-risk but some changes move dbt into
**arbitrary-code-execution-with-credentials** territory and must be reviewed by a
human and executed only in a sandboxed runtime:

- new/modified **macros**, `pre-hook`/`post-hook`, `on-run-start`/`on-run-end`,
  or `run-operation`
- new/modified **Python models**
- changes to **`packages.yml` / `dependencies.yml`** (or anything needing
  `dbt deps`)

CI flags PRs that touch these surfaces. They are welcome — they just get extra
scrutiny. PRs that only add SQL/YAML models + tests are the low-risk default.

## Style

- snake_case; `stg_`, `int_`, `fct_`, `dim_` prefixes.
- Every model and column gets a description; every PK gets `not_null` + `unique`;
  every FK gets `relationships`.
- Public marts are `contract: enforced: true`.
