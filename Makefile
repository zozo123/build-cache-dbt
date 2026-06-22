.PHONY: install seeds build test parse kpi clean

export DBT_PROFILES_DIR := $(CURDIR)

install:
	uv venv --python 3.13 .venv
	. .venv/bin/activate && uv pip install -r requirements.txt

seeds:
	. .venv/bin/activate && python scripts/generate_seeds.py

build: seeds
	. .venv/bin/activate && dbt seed && dbt build --exclude resource_type:seed

test:
	. .venv/bin/activate && dbt test

parse:
	. .venv/bin/activate && dbt parse

# Query the headline KPI through the MetricFlow semantic layer.
kpi: parse
	. .venv/bin/activate && mf query --metrics cache_hit_rate,cpu_hours_saved --group-by metric_time__month

clean:
	. .venv/bin/activate && dbt clean
	rm -f *.duckdb *.duckdb.wal
