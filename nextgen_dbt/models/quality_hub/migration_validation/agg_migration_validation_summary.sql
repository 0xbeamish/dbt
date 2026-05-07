{{ config(
    alias="agg_migration_validation_summary",
    materialized="incremental",
    unique_key=["run_date", "signal_key", "grain_keys_hash"],
    incremental_strategy="delete+insert",
    on_schema_change="append_new_columns",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="ANALYTICS_XL",
    tags=["quality_hub", "migration_validation"]
) }}

{#
    Migration validation summary — daily roll-up across signals.

    Grain: (run_date, signal_key, grain_keys, value, threshold_warn, threshold_fail, status).
    One row per signal-day-grain. Status ∈ {pass, warn, fail, info}.

    Phase 1 surfaces:
      - null_rate.{amount_usd, transfer_volume_usd, token_symbol}  (REAL data)
      - watermark.{cube_consumers, bridge_dim_consumers}            (REAL data)
      - parity_drift.all                                            (REAL data)

    Phase-1 stubs (no rows until Bolton+Peter resolve A5 + audit-persistence PR):
      - a_c_agreement (master plan §11 A5 deferred)
      - coverage_gap (Phase 1 only emits C path; b_only/c_only require A path → follow-up)
      - audit_findings.* (audit table not yet persisted)

    Threshold values come from validation_thresholds.yml via the `read_validation_threshold`
    + `build_threshold_case_expr` macros (compile-time YAML walk).

    Cross-ref: Lens B §1.2, master plan §11.
#}

with null_rates as (
    select
        current_date  as run_date,
        'migration_validation.null_rate.' || column_name as signal_key,
        object_construct('chain', chain, 'cube', cube, 'column', column_name) as grain_keys,
        sha1(concat_ws('|', chain, cube, column_name)) as grain_keys_hash,
        null_rate as value,
        {{ build_threshold_case_expr('migration_validation', 'null_rate', 'warn_above', 'column_name') }} as threshold_warn,
        {{ build_threshold_case_expr('migration_validation', 'null_rate', 'fail_above', 'column_name') }} as threshold_fail
    from {{ ref('vw_migration_validation_null_rates') }}
    where block_date = (
        select max(block_date) from {{ ref('vw_migration_validation_null_rates') }}
    )
),

watermarks as (
    select
        current_date  as run_date,
        'migration_validation.watermark.' || consumer_class as signal_key,
        object_construct(
            'consumer_model', consumer_model,
            'chain', chain,
            'dimension_name', dimension_name
        ) as grain_keys,
        sha1(concat_ws('|', consumer_model, chain, dimension_name)) as grain_keys_hash,
        age_hours as value,
        {{ build_threshold_case_expr('migration_validation', 'watermark_age_hours', 'warn_above', 'consumer_class') }} as threshold_warn,
        {{ build_threshold_case_expr('migration_validation', 'watermark_age_hours', 'fail_above', 'consumer_class') }} as threshold_fail
    from {{ ref('vw_migration_validation_watermarks') }}
),

-- parity_drift: roll up per (chain, contract, branch=all). Phase 1 only computes 'all'.
parity_drift as (
    select
        current_date  as run_date,
        'migration_validation.parity_drift.all' as signal_key,
        object_construct(
            'chain', chain,
            'contract_address', contract_address,
            'metric', metric,
            'magnitude_bucket', magnitude_bucket
        ) as grain_keys,
        sha1(concat_ws('|', chain, contract_address, metric, magnitude_bucket)) as grain_keys_hash,
        rel_diff as value,
        {{ read_validation_threshold('migration_validation', 'parity_drift.all', 'warn_relative') }}::float as threshold_warn,
        {{ read_validation_threshold('migration_validation', 'parity_drift.all', 'fail_relative') }}::float as threshold_fail
    from {{ ref('vw_migration_validation_parity_cube_diff') }}
    where branch = 'all'
      and block_date = (
        select max(block_date) from {{ ref('vw_migration_validation_parity_cube_diff') }}
    )
),

unioned as (
    select * from null_rates
    union all
    select * from watermarks
    union all
    select * from parity_drift
)

-- Each run inserts a single run_date (= current_date); delete+insert on
-- (run_date, signal_key, grain_keys_hash) handles dedup. Status bucketed once at the
-- bottom rather than per-CTE.
select
    run_date,
    signal_key,
    grain_keys,
    grain_keys_hash,
    value,
    threshold_warn,
    threshold_fail,
    case
        when value is null            then 'info'
        when value >= threshold_fail  then 'fail'
        when value >= threshold_warn  then 'warn'
        else 'pass'
    end as status
from unioned
