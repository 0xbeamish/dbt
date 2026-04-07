install:
	source syncenv && uv pip install -r requirements.txt && dbt deps

# Drop target and dbt_packages directories and reinstall dependencies
dbt-reset:
	rm -rf target dbt_packages
	dbt deps

# As of 4/2/2024, compile and test will be run via Github cloud agent.
# Running locally without creds is not possible in Snowflake, but we are actively working on a solution.
dbt-compile:
	dbt compile

dbt-test:
	dbt test

pipcompile:
	uv pip compile --annotation-style=line requirements.in -o requirements.txt --no-strip-extras

generate_schema:
	python3 dbt_scripts/generate_schema.py

clean-dev-schema:
	python3 dbt_scripts/clean_dev_schema.py

add_snapshot:
	python3 dbt_scripts/add_snapshot.py

build-models:
	@echo "Running dbt build for models: $(filter-out $@,$(MAKECMDGOALS))"
	@dbt build -s $(foreach model,$(filter-out $@,$(MAKECMDGOALS)),$(model)+) --exclude "*iceberg*"

# Make target to automatically compare changes in your feature branch with the current state of prod
compare_dev_schema_target:
	# Make manifests/ directory if it doesn't already exist
	mkdir -p manifests/

	# Download the prod manifest and partial_parse from S3
	aws s3 cp s3://artemis-internal/dbt-artifacts/dbt/manifest.json manifests/manifest.json
	aws s3 cp s3://artemis-internal/dbt-artifacts/dbt/partial_parse.msgpack manifests/partial_parse.msgpack || true

	# Compare prod manifest on feature branch with prod manifest on main
	dbt ls --select state:modified.body --state ./manifests/ --target prod

	# Clean up
	rm -rf manifests/
%:
	@:

# Make target to automatically build the models that have changed in your feature branch with the current state of prod
build_dev_schema_target:
	# Make manifests/ directory if it doesn't already exist
	mkdir -p manifests/

	# Download the prod manifest and partial_parse from S3
	aws s3 cp s3://artemis-internal/dbt-artifacts/dbt/manifest.json manifests/manifest.json
	aws s3 cp s3://artemis-internal/dbt-artifacts/dbt/partial_parse.msgpack manifests/partial_parse.msgpack || true

	# Compare prod manifest on feature branch with prod manifest on main
	dbt build --select state:modified.body --state ./manifests/ --target prod --no-partial-parse

	# Clean up
	rm -rf manifests/
%:
	@:


make refresh_manual_labels:
	dbt build -s dim_global_labeled_addresses dim_all_addresses_labeled_gold dim_all_addresses_labeled_silver --target prod