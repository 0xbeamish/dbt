{{ config(
    alias="dim_metric_catalog",
    materialized="table",
    snowflake_warehouse="NEXTGEN_EVM_XS",
    database="CORE",
    schema="METRICS",
    group="metrics",
    tags=["metrics", "catalog", "analyst_entry_point", "phase1"],
    contract={"enforced": true}
) }}

-- Phase 1.5 discoverability catalog per documentation/plans/2026-04-22-metrics-mart-v1.md §1.5.
-- Artemis canonical_view points at the labeled view per §A1. See PR for rationale.

select
    metric_name,
    definition,
    canonical_view,
    canonical_filter,
    canonical_group_by,
    owning_cube,
    shape,
    parity_status,
    legacy_source,
    last_changed_at,
    parse_json(tags) as tags,  -- PARSE_JSON returns VARIANT natively; array access (tags[0], array_size(tags)) works on VARIANT-wrapped arrays
    current_date() as data_through_date

from {{ ref('metric_catalog_seed') }}
