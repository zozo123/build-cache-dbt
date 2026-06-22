# ADR 0001: Where to Run dbt End-to-End, and How to Confine AI Agents

- **Status:** Accepted
- **Date:** 2026-06-22
- **Deciders:** Data Platform / Analytics Engineering, Staff Architecture
- **Tags:** dbt, agent-safety, ci-cd, semantic-layer, least-privilege

## Context

We are standardizing how dbt runs end-to-end, and specifically where AI coding
agents do dbt work and how their blast radius is bounded. The first real use
case is modeling **build-cache / build-monitor telemetry** into a data mart with
a governed semantic layer (cache-hit-rate, build-duration, queue-time metrics).

Two facts drive every decision below:

1. **dbt is a software delivery pipeline, not a notebook.** Code flows: git
   branch → PR review → CI (compile + Slim CI build against an ephemeral schema)
   → merge → deploy-on-merge to prod. Each environment binds to its own
   least-privilege warehouse service role and target schema. Observability
   (run_results, freshness, test status) closes the loop and is itself modeled
   as data.

2. **dbt's surface looks like SQL, but it is an arbitrary-code-execution engine
   that runs on the runner with warehouse credentials and outbound network in
   scope.** Jinja macros, `pre-hook`/`post-hook`, `on-run-start`/`on-run-end`,
   `run-operation`, and Python models (Snowpark / dbt-spark / dbt-fal) all
   execute attacker-controllable code *in the agent's process*, before and
   around every SQL statement. `packages.yml` / `dependencies.yml` pull
   third-party code that runs with the **same authority** at parse/compile time
   — before any test or contract gate fires.

This forces a distinction that the rest of the ADR is built on:

- A **data-plane** control (branch + DB role) bounds *what SQL the warehouse
  will execute and what objects a credential can touch*.
- An **execution-plane** risk (code in macros/hooks/run-operation/Python/
  packages, secret reads, filesystem access, network egress) is *not* bounded by
  branch + role at all. It lives on the runner.

The prior framing — *"Don't run ALL dbt on Islo; run AI-driven dbt on Islo when
branch + DB role are not enough"* — is correct, and this ADR makes "not enough"
precise.

## Decision

### 1. The right way to run dbt e2e (substrate-independent)

We treat the dbt project as software with a layered, contract-and-test-enforced
lifecycle. Humans and agents **author the same way** (branch + PR); the pipeline
is the enforcement boundary.

1. **Sources** declared in YAML with `loaded_at_field` + freshness thresholds;
   `dbt source freshness` on the telemetry feeds. No model selects from
   `information_schema` or hard-coded tables.
2. **Staging** (`stg_<source>__<entity>`, views): 1:1 with source tables, light
   transforms only (rename, cast, coalesce) — no joins, no business logic.
   Exactly one `source()` per staging model; everything downstream `ref()`s
   staging.
3. **Intermediate** (`int_<entity>_<verb>`, ephemeral/view): reusable business
   logic (joins, dedupe, sessionization of build events). Private, not exposed
   to BI.
4. **Marts** (`fct_<process>`, `dim_<entity>`, tables/incremental) grouped by
   domain (`marts/build/`, `marts/cache/`). Facts at explicit grain (one build,
   one cache lookup); dims describe entities (agent, project, target, node).
   Each mart is the consumption contract.
5. **Contracts** (`contract: enforced: true`) on mart/public models — every
   column name + type declared, with `access:` and model versions for breaking
   changes. Schema breaks fail at build time, not silently in BI.
6. **Semantic layer (MetricFlow):** semantic models on mart facts; metrics
   defined once (`cache_hit_rate` as a ratio, `avg_build_duration`,
   `p95_queue_time`) and queried via the Semantic Layer. BI never hand-rolls
   metric SQL.
7. **Tests at every layer:** `unique`+`not_null` on every PK, `relationships` on
   every FK as the baseline; `accepted_values`, singular tests for business
   invariants (`cache_hits <= cache_lookups`), `dbt_utils`/`dbt_expectations`
   for distribution/freshness.
8. **Docs as part of the PR:** model/column descriptions, `exposures:` for
   downstream dashboards and semantic-layer consumers, `dbt docs generate` for
   lineage.
9. **CI = Slim CI on the diff:** on every PR, `dbt deps` → `dbt compile` →
   `dbt build --select state:modified+ --defer --state <prod-manifest>` against
   a **fresh per-PR ephemeral schema** using the `ci` role. Merge is gated on
   compile + contracts + tests + freshness. Treat the last successful **prod
   manifest** as the deferral state artifact, stored in artifact storage; **it
   must not be writable by the agent/dev role** (a tampered manifest changes run
   scope and can mask regressions).
10. **Promote by target, not by copy:** the same compiled DAG runs in
    dev / ci / prod; only target + credentials change. Production runs execute
    from the deploy branch on a **trusted runner holding the prod role** — never
    from a developer or agent laptop. Pin dbt + adapter + package versions;
    inject creds via OIDC / short-lived tokens, never long-lived keys in repo or
    agent context.

### 2. The layered confinement model

Five concentric layers, each assuming the one inside it can be hostile or buggy,
ordered cheapest/innermost to strongest/outermost. The crucial property is
**what each layer actually bounds** — and what it does not.

| Layer | Control | Bounds | Does NOT bound |
|---|---|---|---|
| **L0 — Identity / credentials** | Short-lived, least-privilege warehouse role per env + per schema; prod role lives only on the CI runner | What any dbt invocation can touch in the **warehouse** (data plane) | Runner-side code execution, secret reads, network egress |
| **L1 — Source control / merge gate** | Branch protection + required PR review + required status checks | What code reaches **prod** (the deployed diff) | What runs during authoring/iteration, before merge |
| **L2 — Pipeline / runner** | CI/CD in fresh disposable containers, creds injected per-job, torn down after | Credential **lifetime** and host state of trusted runs | The agent's *own* runtime when it executes dbt directly |
| **L3 — Contracts / tests / freshness** | Model contracts + tests + freshness gates | **Bad-but-valid** changes (schema/invariant breaks) | Malicious code that runs *before* the gate (parse/compile/hooks) |
| **L4 — Execution sandbox (Islo)** | Network-egress-controlled, credential-scoped (brokered short-lived creds the agent never sees in plaintext), disposable runtime for the **agent process itself** | The **execution plane**: arbitrary code in macros/hooks/run-operation/Python, package code, secret/filesystem access, outbound network | (Outermost — this is the wall) |

**The load-bearing principle:** *branch + role gate the MERGE and the DATA; only
the sandbox gates the RUN.* Map every agent capability to the lowest layer that
actually bounds it. If no layer below L4 bounds it, you are in sandbox territory.

L0–L3 fully contain the **warehouse blast radius** of any SQL that executes.
They do **not** contain the **host/credential blast radius**, and dbt's
Jinja/hooks/run-operation/Python surface lives at the host level. **That gap is
exactly what L4 closes** — and the only thing that closes it.

### 3. The author-vs-execute distinction (the heart of this ADR)

> **dbt AUTHORING — editing SQL/YAML/macros/Python and opening a PR — is safely
> confined by branch + DB role + CI. Nothing is privileged about authoring text.**
>
> **dbt EXECUTION becomes dangerous, and warrants an ephemeral sandbox, precisely
> when the agent can run code-with-credentials: macros, pre/post hooks,
> on-run-start/end, run-operation, Python models, package installs (`dbt deps`),
> or arbitrary shell/network — because each of those is arbitrary code execution
> that a warehouse role cannot see and cannot bound.**

Branch + role + CI are **sufficient** when:

- The agent **only authors and opens PRs**; a human (or the trusted CI runner)
  performs every privileged build.
- The agent holds **only a dev role** scoped to its own throwaway schema,
  read-only on allow-listed sources — no prod write, no `GRANT`, no
  account-admin, no warehouse-create.
- The agent has **no standing credentials** and **no uncontrolled network
  egress** (creds injected per-task, short-lived, revoked after).
- Execution is limited to **`dbt parse` / `compile` / `list`** (no live
  warehouse session, no hook execution), or runs only against synthetic/
  non-sensitive data in a disposable schema.
- The change introduces **no** new/modified macros, hooks, `on-run-*`,
  `run-operation`, or Python models, and **does not touch** `packages.yml` /
  `dependencies.yml`.
- A human reviews the diff — *specifically the code-execution surfaces (macros,
  hooks, packages, `.py` models), not just the SELECTs* — before any run with
  real credentials.

You **MUST escalate the agent's runtime to an Islo-style sandbox** when:

- The change **adds or modifies any macro, pre/post hook, `on-run-start`/
  `on-run-end`, or `run-operation`** — arbitrary Jinja/SQL runs around every
  statement with the connection open.
- The change **adds or modifies Python models** — full Python on the runner with
  a warehouse session and network.
- The change **touches `packages.yml` / `dependencies.yml` or runs `dbt deps`**
  — third-party code executes at parse/compile with full runner authority
  (supply chain).
- The agent **executes `dbt run`/`build`/`seed`/`snapshot`/`test`** against a
  real (non-throwaway) credential — hooks and macros now run live.
- The agent runs **unattended** (scheduled loop, auto-merge) so code reaches
  privileged execution before human eyes.
- The agent holds **standing or broad credentials, cloud creds, or repo
  secrets** that runner-side code could read and exfiltrate — the agent context
  window is itself an exfiltration path.
- The runner has, or could reach, **outbound network beyond the warehouse host**
  — egress is the exfiltration channel no DB grant can close.
- The warehouse role available to the agent is **broader than a single scratch
  schema** — DB role no longer bounds blast radius.
- The agent can **modify CI/CD config, the orchestrator (dbt Cloud job, Airflow/
  Dagster DAG), or deploy credentials** — then the CI gate is an attack surface,
  not a control, and the agent can self-promote to prod.
- **Untrusted input flows into compiled Jinja/SQL** (prompt-injected model
  names, `var()` values, source rows used in `run-operation`) — classic
  injection into a privileged session.
- Profiles/creds are resolved from **env vars / files / keychain the agent
  process can read**, rather than brokered short-lived creds the agent never
  sees.

### 4. Correct dbt e2e lifecycle for the telemetry use case

```
[build-cache / build-monitor telemetry]
        │  (sources: loaded_at_field + freshness)
        ▼
   sources ──► staging (stg_*, views, 1:1, ref-only downstream)
                   │
                   ▼
             intermediate (int_*, ephemeral — joins, sessionization, dedupe)
                   │
                   ▼
   marts/build/ (fct_build, dim_agent, dim_project, dim_target, dim_node)
   marts/cache/ (fct_cache_lookup)        ── contracts enforced ──┐
                   │                                              │
                   ▼                                              ▼
         semantic layer (MetricFlow):                    BI / consumers
         cache_hit_rate (ratio),
         avg_build_duration, p95_queue_time
```

**Execution lifecycle:**

```
author (branch)            CI (per-PR, ephemeral schema)        merge        deploy (trusted runner)
  edit SQL/YAML  ──PR──►   dbt deps → compile →                ──►   dbt build (prod role)
  (+macros/py?)            dbt build --select state:modified+         + upload new prod manifest
                          --defer --state <prod-manifest>             (state baseline for next Slim CI)
                          + contracts + tests + freshness
       │                            │                                          │
   L0/L1 confine              run inside L4 sandbox                    prod role NEVER held
   (if author-only)           if change crosses an                    by agent or human
                              execution-plane trigger
```

Observability (`run_results.json`, `manifest.json`, freshness, test outcomes) is
loaded back as sources and modeled through the same staging→marts→semantic-layer
pipeline, governed identically. State artifacts are read-only to dev/agent roles.

## Consequences

**Positive**

- One mental model for humans and agents: everyone authors via branch + PR; the
  pipeline enforces. Agent safety is the *same* lifecycle plus a runtime wall,
  not a parallel process.
- The author/execute line is operational, not philosophical: a reviewer or CI
  step can mechanically check "does this diff touch macros / hooks /
  `run-operation` / `.py` models / `packages.yml`?" and route to the sandbox
  automatically.
- Warehouse blast radius is contained by L0–L3 for *all* paths; host/credential
  blast radius is contained by L4 exactly when it matters, so we don't pay
  sandbox overhead for pure authoring.
- Metrics are defined once in the semantic layer; BI cannot drift.

**Negative / costs**

- Maintaining per-env least-privilege roles, ephemeral CI/sandbox schemas,
  brokered short-lived creds, and a protected prod-manifest artifact is real
  platform work.
- Slim CI requires a trustworthy, non-agent-writable state artifact; getting
  deferral + state integrity right is fiddly.
- The escalation triggers add a classification step before privileged execution;
  teams must resist the temptation to over-grant the dev role to "make it just
  work."

**Failure modes this explicitly rejects**

- Treating dbt as "just SQL" and reviewing only SELECTs — hooks/`run-operation`/
  Python execute regardless of how benign the SELECTs look.
- Relying on the warehouse role alone against code execution — it cannot see
  runner-side code, secret reads, or egress.
- Open network egress from the dbt runtime — without deny-all-except-warehouse
  (+pinned registry), the confinement is theater.
- Long-lived/broad creds injected into a sandbox the agent can read — defeats
  disposability; creds must be brokered, short-lived, unseen.
- Running prod dbt from a dev/agent machine, or letting the agent edit CI/
  orchestrator config — both collapse the merge gate entirely.

## Decision Rubric

| Scenario | Sufficient control |
|---|---|
| Agent edits SQL/YAML only and opens a PR; a human or CI runs dbt | Branch + DB role + CI (L0–L3). No sandbox needed. |
| Agent runs `dbt parse` / `compile` / `list` only (no warehouse session) | Branch + dev role; no live creds touched. No sandbox. |
| Agent runs `dbt build` on its own models against a throwaway scratch schema, change adds no hooks/macros/packages/Python, human reviews before any real-cred run | Branch + least-privilege dev role + CI. No sandbox. |
| Change adds/modifies a macro, pre/post hook, `on-run-start/end`, or `run-operation` | Escalate to L4 sandbox (egress-controlled, brokered creds, disposable). |
| Change adds/modifies a Python model (Snowpark/dbt-spark/dbt-fal) | Escalate to L4 sandbox — full Python + network on the runner. |
| Change touches `packages.yml`/`dependencies.yml` or runs `dbt deps` | Escalate to L4 sandbox — third-party code runs at parse/compile. |
| Agent runs unattended / auto-merge / scheduled loop | Escalate to L4 sandbox — code reaches privileged execution before human review. |
| Agent holds standing/broad creds, cloud creds, or repo secrets readable by its process | Escalate to L4 sandbox — context window is an exfiltration path. |
| Runner has outbound network beyond the warehouse host | Escalate to L4 sandbox — egress is the exfiltration channel; DB role can't stop it. |
| Agent's warehouse role spans more than one scratch schema (shared dev, cross-schema, any prod write) | Tighten the role to a single scratch schema; if not possible, escalate to L4 sandbox. |
| Agent can modify CI config, orchestrator DAG/jobs, or deploy creds | Escalate to L4 sandbox AND remove that access — otherwise the CI gate is an attack surface, not a control. |
| Untrusted input (model names, `var()`, source rows) flows into compiled Jinja / `run-operation` | Escalate to L4 sandbox — injection into a privileged session. |
| Production deploy (`dbt build` against prod) | Trusted CI runner holding the prod role only. Never the agent, never a laptop. |
