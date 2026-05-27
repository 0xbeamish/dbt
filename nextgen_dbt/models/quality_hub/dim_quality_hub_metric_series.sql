{{ config(
    alias="dim_quality_hub_metric_series",
    materialized="table",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XS",
    tags=["quality_hub", "comparison", "semantic_config"]
) }}

{#
    Lightweight semantic config for Quality Hub observation series.

    The seed maps legacy QH comparison-view labels (`stablecoin_supply` +
    `nextgen_scrubbed`) into the target-state taxonomy (`metric=supply`,
    `metric_type=circulating`, `source=nextgen`). This model makes the config
    queryable and attaches threshold fields from validation_thresholds.yml's dbt
    var mirror.
#}

with source_config as (
    select
        series_key,
        legacy_qh_metric,
        legacy_qh_source,
        domain,
        metric,
        metric_type,
        source,
        series_label,
        unit,
        grain_type,
        source_model,
        nullif(source_column, '') as source_column,
        nullif(source_extraction_note, '') as source_extraction_note,
        comparison_group,
        is_diffable::boolean as is_diffable,
        threshold_key,
        parity_status,
        methodology_version,
        nullif(notes, '') as notes
    from {{ ref('quality_hub_metric_series_seed') }}
),

with_thresholds as (
    select
        sc.*,
        {{ build_threshold_case_expr('comparison', 'metrics', 'warn_relative',  'threshold_key') }}::float as warn_relative,
        {{ build_threshold_case_expr('comparison', 'metrics', 'fail_relative',  'threshold_key') }}::float as fail_relative,
        {{ build_threshold_case_expr('comparison', 'metrics', 'absolute_floor', 'threshold_key') }}::float as absolute_floor,
        {{ build_threshold_case_expr('comparison', 'metrics', 'direction',       'threshold_key') }}::varchar as threshold_direction,
        {{ build_threshold_case_expr('comparison', 'metrics', 'parity_status',  'threshold_key') }}::varchar as threshold_parity_status
    from source_config sc
)

select
    series_key,
    legacy_qh_metric,
    legacy_qh_source,
    domain,
    metric,
    metric_type,
    source,
    series_label,
    unit,
    grain_type,
    source_model,
    source_column,
    source_extraction_note,
    comparison_group,
    is_diffable,
    threshold_key,
    coalesce(parity_status, threshold_parity_status)::varchar as parity_status,
    methodology_version,
    notes,
    warn_relative,
    fail_relative,
    absolute_floor,
    threshold_direction as direction,
    current_timestamp::timestamp_ntz as loaded_at
from with_thresholds
