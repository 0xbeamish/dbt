{{ config(
    alias="dim_metric_catalog",
    materialized="table",
    snowflake_warehouse="NEXTGEN_EVM_MEDIUM",
    database="CORE",
    schema="METRICS",
    group="metrics",
    tags=["metrics", "catalog", "analyst_entry_point", "phase1"],
    contract={"enforced": true}
) }}

-- CORE.METRICS.DIM_METRIC_CATALOG — analyst-facing discoverability catalog.
--
-- One row per analyst-exposed metric. Each row documents the metric's canonical
-- compute path (canonical_view + canonical_filter + canonical_group_by) and its
-- materialization home (owning_cube), plus parity + freshness signal columns for
-- consumer confidence.
--
-- v1 seeds 20 metrics covering the stablecoin transfer family (all / artemis / p2p
-- branches), pending Phase 2 supply + fees families, and nextgen-only release +
-- deposit volume columns. Future: generated from semantic_models: yml (plan §2.4).
--
-- Artemis-branch metrics point canonical_view at GOLD.EVM.VW_TOKEN_TRANSFERS_LABELED
-- (not the cube) per A1 ratification 2026-04-23 — the cube's 10-to-5-dim grain
-- collapse dropped the label dims the artemis filter requires, so consumers must
-- query the labeled view directly for artemis_* metrics.
--
-- Per Joanna §6 + plan §1.5: every row carries the 'analyst_entry_point' tag for
-- Huntress discovery.
--
-- See documentation/plans/2026-04-22-metrics-mart-v1.md §1.5 for the authoritative
-- spec and §A1 for the artemis canonical_view rationale.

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
    parse_json(tags) as tags,  -- PARSE_JSON returns VARIANT natively; the array shape survives at query time (tags[0], array_size(tags), etc. work on VARIANT-wrapped arrays). Schema.yml contract enforces data_type=variant per project convention.

    -- Freshness columns per plan §1.6 — populated via SELECT, never via Snowflake
    -- column DEFAULT. dim_metric_catalog is a static snapshot rebuilt on each run,
    -- so data_through_date reflects the run date rather than an underlying block_date.
    current_timestamp::timestamp_ntz as computed_at,
    current_date() as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    -- plan §1.6 freshness column; for table models, reflects --full-refresh CLI flag only (every
    -- non-FR run does a full replace of the table, so the flag is almost always FALSE in practice)
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress

from {{ ref('metric_catalog_seed') }}
