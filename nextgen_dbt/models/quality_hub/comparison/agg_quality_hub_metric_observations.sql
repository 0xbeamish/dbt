-- Adapter refs are emitted inside `quality_hub_preferred_comparison_source_rows()`;
-- keep explicit depends_on hints so dbt lineage and lightweight doc generators see
-- the full canonical QH input graph.
-- depends_on: {{ ref('agg_daily_evm_transfer_metrics_chain_contract') }}
-- depends_on: {{ ref('agg_daily_evm_supply_metrics_chain_contract') }}
-- depends_on: {{ ref('agg_daily_evm_fees_metrics_chain_asset_class') }}
-- depends_on: {{ ref('vw_coingecko_daily_token_observations_by_chain') }}
-- depends_on: {{ ref('agg_dune_stablecoin_supply') }}
-- depends_on: {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
-- depends_on: {{ source('LEGACY_PROD', 'agg_daily_stablecoin_breakdown_with_labels_silver') }}
-- depends_on: {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_fees') }}
-- depends_on: {{ source('LEGACY_PROD', 'agg_defillama_chain_fees_rev_tvl_dex_vol_gold') }}

{{ config(
    alias="agg_quality_hub_metric_observations",
    materialized="incremental",
    unique_key=[
        "run_date",
        "block_date",
        "grain_type",
        "aggregate_key_hash",
        "metric",
        "metric_type",
        "source",
        "unit"
    ],
    incremental_strategy="delete+insert",
    on_schema_change="fail",
    pre_hook="{% if is_incremental() %}delete from {{ this }} where run_date = current_date{% endif %}",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "comparison", "canonical_observations"]
) }}

{#
    Canonical long Quality Hub observations.

    This model is the target-state storage layer described in
    documentation/metrics/planning/2026-05-26-quality-hub-metrics-cubes-target-state-refactor.md.
    It normalizes inline source-adapter rows into a durable taxonomy:

      aggregate keys + metric + metric_type + source + unit + value

    The table intentionally stores a rolling 90-day metric window per run_date.
    Each scheduled run refreshes the current run_date snapshot only; historical
    run_date snapshots are retained until an explicit retention policy changes
    that contract.

    `legacy_qh_metric` and `legacy_qh_source` are bridge keys used to map inline
    adapter rows into the semantic config. Consumers should read the canonical
    `domain`, `metric`, `metric_type`, `source`, and `series_label` columns.

    Wide comparison grids and pairwise diffs should derive from this model; they
    should not be the canonical storage contract.
#}

with source_rows as (
    {{ quality_hub_preferred_comparison_source_rows() }}
),

latest_window as (
    -- Belt-and-suspenders 90-day bound. quality_hub_preferred_comparison_source_rows()
    -- applies the same -90d filter inside its source CTEs (partition pruning), but not
    -- every UNION-ALL arm is guaranteed to carry it, so this is the single authoritative
    -- enforcement of the "rolling 90-day window per run_date" storage contract above.
    -- Keep it: dropping it would couple that contract to all upstream arms staying bounded.
    select *
    from source_rows
    where block_date >= dateadd('day', -90, current_date)
),

mapped as (
    select
        current_date::date as run_date,
        sr.block_date,
        cfg.domain,
        cfg.grain_type,
        sr.chain,
        sr.contract_address,
        sr.symbol,
        sr.artemis_protocol_id,
        sr.labeled_transfer_type,
        cfg.metric,
        cfg.metric_type,
        cfg.source,
        cfg.series_label,
        cfg.unit,
        sr.value,
        cfg.source_model,
        cfg.source_column,
        cfg.source_extraction_note,
        cfg.comparison_group,
        cfg.is_diffable,
        coalesce(sr.tolerance_relative, cfg.warn_relative)::float as tolerance_relative,
        coalesce(sr.tolerance_absolute, cfg.absolute_floor)::float as tolerance_absolute,
        cfg.warn_relative,
        cfg.fail_relative,
        cfg.absolute_floor,
        coalesce(sr.direction, cfg.direction)::varchar as direction,
        coalesce(sr.source_parity_status, cfg.parity_status)::varchar as parity_status,
        cfg.methodology_version,
        sr.source_status,
        sr.source_abs_diff_vs_legacy,
        sr.source_rel_diff_vs_legacy,
        sr.legacy_qh_metric,
        sr.legacy_qh_source,
        sr.emitted_from_model
    from latest_window sr
    inner join {{ ref('dim_quality_hub_metric_series') }} cfg
        on  sr.legacy_qh_metric = cfg.legacy_qh_metric
        and sr.legacy_qh_source = cfg.legacy_qh_source
        and sr.grain_type       = cfg.grain_type
)

select
    run_date,
    block_date,
    domain,
    grain_type,
    md5(concat_ws('|',
        coalesce(grain_type, ''),
        coalesce(chain, ''),
        coalesce(lower(contract_address), ''),
        coalesce(symbol, ''),
        coalesce(artemis_protocol_id, ''),
        coalesce(labeled_transfer_type, '')
    ))::varchar as aggregate_key_hash,
    chain,
    lower(contract_address)::varchar as contract_address,
    symbol,
    artemis_protocol_id,
    labeled_transfer_type,
    metric,
    metric_type,
    source,
    series_label,
    unit,
    value,
    source_model,
    source_column,
    source_extraction_note,
    comparison_group,
    is_diffable,
    tolerance_relative,
    tolerance_absolute,
    warn_relative,
    fail_relative,
    absolute_floor,
    direction,
    parity_status,
    methodology_version,
    source_status,
    source_abs_diff_vs_legacy,
    source_rel_diff_vs_legacy,
    legacy_qh_metric,
    legacy_qh_source,
    emitted_from_model,
    current_timestamp::timestamp_ntz as loaded_at
from mapped
