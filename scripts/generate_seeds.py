#!/usr/bin/env python3
"""Generate deterministic, realistic build-cache / build-monitor seed data.

Models an Incredibuild-style distributed build:
  - builds        : one row per build run
  - build_tasks   : one row per compile/link task within a build (the grain that
                    carries cache hit/miss and remote-execution facts)
  - agents        : helper machines that execute tasks

Deterministic (fixed RNG seed) so `dbt build` is reproducible in CI and diffs
are stable. Re-run with: python scripts/generate_seeds.py
"""
from __future__ import annotations

import csv
import datetime as dt
import os
import random

random.seed(42)  # reproducible seeds -> reproducible marts -> reviewable diffs

HERE = os.path.dirname(os.path.abspath(__file__))
SEED_DIR = os.path.join(os.path.dirname(HERE), "seeds")
os.makedirs(SEED_DIR, exist_ok=True)

REGIONS = ["us-east-1", "us-west-2", "eu-west-1", "ap-south-1"]
PROJECTS = ["chromium", "unreal-engine", "monorepo-core", "driver-pack", "game-client"]
BUILD_TYPES = ["ci", "local", "release"]
TENANTS = ["acme-corp", "globex", "initech", "umbrella"]

N_AGENTS = 60
N_BUILDS = 800
START = dt.datetime(2026, 1, 1)

# ---- agents ---------------------------------------------------------------
agents = []
for i in range(N_AGENTS):
    agents.append(
        {
            "agent_id": f"agent-{i:04d}",
            "region": random.choice(REGIONS),
            "cores": random.choice([8, 16, 32, 64]),
            "is_cloud": random.random() < 0.7,
            "created_at": (START - dt.timedelta(days=random.randint(0, 400))).isoformat(),
        }
    )

with open(os.path.join(SEED_DIR, "seed_agents.csv"), "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(agents[0].keys()))
    w.writeheader()
    w.writerows(agents)

# ---- builds + tasks -------------------------------------------------------
builds = []
tasks = []
task_seq = 0

for b in range(N_BUILDS):
    build_id = f"build-{b:06d}"
    tenant = random.choice(TENANTS)
    project = random.choice(PROJECTS)
    build_type = random.choices(BUILD_TYPES, weights=[6, 3, 1])[0]
    started = START + dt.timedelta(
        days=random.randint(0, 150), seconds=random.randint(0, 86400)
    )
    n_tasks = random.randint(40, 600)

    # A project that has been built before warms the cache: higher hit rate.
    base_hit_rate = random.uniform(0.45, 0.92)
    remote_share = random.uniform(0.55, 0.95)  # share of tasks distributed to helpers

    build_cpu = 0.0
    build_saved = 0.0
    build_bytes = 0
    for _ in range(n_tasks):
        task_seq += 1
        cacheable = random.random() < 0.9  # link/codegen steps may be non-cacheable
        is_hit = cacheable and (random.random() < base_hit_rate)
        is_remote = random.random() < remote_share
        # A miss costs real CPU; a hit costs ~5% (just fetch+verify) and "saves" the rest.
        full_cost = round(random.uniform(0.5, 12.0), 3)
        cpu_seconds = round(full_cost * (0.05 if is_hit else 1.0), 3)
        cpu_saved = round(full_cost - cpu_seconds, 3) if is_hit else 0.0
        bytes_served = random.randint(50_000, 8_000_000) if is_hit else 0

        build_cpu += cpu_seconds
        build_saved += cpu_saved
        build_bytes += bytes_served

        tasks.append(
            {
                "task_id": f"task-{task_seq:08d}",
                "build_id": build_id,
                "agent_id": random.choice(agents)["agent_id"],
                "task_kind": random.choice(["compile", "compile", "compile", "link", "codegen"]),
                "is_cacheable": cacheable,
                "cache_status": ("hit" if is_hit else ("miss" if cacheable else "skip")),
                "executed_remotely": is_remote,
                "cpu_seconds": cpu_seconds,
                "cpu_seconds_saved": cpu_saved,
                "bytes_served": bytes_served,
            }
        )

    duration = round(build_cpu / max(1, int(remote_share * 20)) + random.uniform(5, 60), 1)
    builds.append(
        {
            "build_id": build_id,
            "tenant": tenant,
            "project": project,
            "build_type": build_type,
            "started_at": started.isoformat(),
            "duration_seconds": duration,
            "task_count": n_tasks,
            "ib_version": random.choice(["10.2.1", "10.3.0", "11.0.0"]),
        }
    )

with open(os.path.join(SEED_DIR, "seed_builds.csv"), "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(builds[0].keys()))
    w.writeheader()
    w.writerows(builds)

with open(os.path.join(SEED_DIR, "seed_build_tasks.csv"), "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(tasks[0].keys()))
    w.writeheader()
    w.writerows(tasks)

print(f"wrote {len(agents)} agents, {len(builds)} builds, {len(tasks)} tasks to {SEED_DIR}")
