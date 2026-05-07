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
    Migration validation summary — daily roll-up at the hub-expected signal_key shape.

    Hub frontend (lib/hub/signals.ts SIGNAL constants) expects exactly these signals on the
    migration_validation module:
      - migration_validation.a_c_agreement
      - migration_validation.coverage_gap
      - migration_validation.null_rates
      - migration_validation.watermarks
      - migration_validation.audit_findings
    (threshold_breach_summary is the 6th hub signal but it is computed in-app from the
    other rows; no dbt signal_key for it.)

    Sub-keys (e.g. null_rate.amount_usd, watermark.cube_consumers, parity_drift.all)
    are rolled up at this layer via WORST-CASE STATUS — worst rank across sub-keys becomes
    the parent signal's status. status rank ordering: fail (3) > warn (2) > pass (1) > info (0).
    Grain: (run_date, universe, chain). Phase 1 universe is 'stablecoin', chain is 'ethereum'
    (multi-chain rollout is post-Phase-1 per the master plan ETH-only scope).

    Phase 1 fires real data on `null_rates` and `watermarks`. The other three signals
    surface as 0-row CTEs because their upstream views are stubs / incomplete:
      - a_c_agreement       — vw_*_a_c_agreement is a stub per master plan §11 A5
                              (defer concrete shape to Bolton/Peter coordination).
      - coverage_gap        — A path (legacy waterfall fact) not registered as a source;
                              b_only/c_only counts unknowable until follow-up PR.
      - audit_findings      — audit persistence pattern not yet implemented (the
                              validate-stablecoin-contracts skill is on a separate branch).

    parity_drift is intentionally NOT emitted as a signal_key — it isn't on the hub's
    expected list. The underlying view (vw_migration_validation_parity_cube_diff) still
    materialises and is available for drill-down via direct query.

    Threshold values flow through the `build_threshold_case_expr` macro on the
    null_rate / watermark_age_hours sub-keys; the rolled-up summary row has threshold_warn
    and threshold_fail = NULL (no single threshold for a worst-case rollup — drill-down
    surfaces the per-sub-key thresholds via the underlying views).

    Cross-ref: master plan §11 + signal-shape fix dispatch 2026-05-08; lib/hub/signals.ts.
#}

with a_c_agreement as (
    select
        current_date as run_date,
        'migration_validation.a_c_agreement' as signal_key,
        object_construct('universe', coalesce(universe, 'stablecoin'), 'chain', chain) as grain_keys,
        sha1(concat_ws('|', coalesce(universe, 'stablecoin'), coalesce(chain, ''))) as grain_keys_hash,
        agreement_rate as value,
        cast(null as float) as threshold_warn,
        cast(null as float) as threshold_fail,
        0 as status_rank
    from {{ ref('vw_migration_validation_a_c_agreement') }}
    where chain = 'ethereum'
),

coverage_gap as (
    -- Phase 1 emits 0 rows: A path (legacy waterfall fact) not registered, so
    -- b_only / c_only counts are unknowable. Hub renders "no data" tile.
    select
        current_date as run_date,
        'migration_validation.coverage_gap' as signal_key,
        object_construct('universe', 'stablecoin', 'chain', chain) as grain_keys,
        sha1(concat_ws('|', 'stablecoin', chain)) as grain_keys_hash,
        cast(null as float) as value,
        cast(null as float) as threshold_warn,
        cast(null as float) as threshold_fail,
        0 as status_rank
    from {{ ref('vw_migration_validation_coverage_shape') }}
    where false
),

null_rates as (
    select
        current_date as run_date,
        'migration_validation.null_rates' as signal_key,
        object_construct('universe', 'stablecoin', 'chain', chain) as grain_keys,
        sha1(concat_ws('|', 'stablecoin', chain)) as grain_keys_hash,
        max(null_rate) as value,
        cast(null as float) as threshold_warn,
        cast(null as float) as threshold_fail,
        max(case
            when null_rate is null then 0
            when null_rate >= ({{ build_threshold_case_expr('migration_validation', 'null_rate', 'fail_above', 'lower(column_name)') }}) then 3
            when null_rate >= ({{ build_threshold_case_expr('migration_validation', 'null_rate', 'warn_above', 'lower(column_name)') }}) then 2
            else 1
        end) as status_rank
    from {{ ref('vw_migration_validation_null_rates') }}
    where block_date = current_date - 1
      and chain = 'ethereum'
    group by chain
),

watermarks as (
    select
        current_date as run_date,
        'migration_validation.watermarks' as signal_key,
        object_construct('universe', 'stablecoin', 'chain', chain) as grain_keys,
        sha1(concat_ws('|', 'stablecoin', chain)) as grain_keys_hash,
        max(age_hours) as value,
        cast(null as float) as threshold_warn,
        cast(null as float) as threshold_fail,
        max(case
            when age_hours is null then 0
            when age_hours >= ({{ build_threshold_case_expr('migration_validation', 'watermark_age_hours', 'fail_above', 'consumer_class') }}) then 3
            when age_hours >= ({{ build_threshold_case_expr('migration_validation', 'watermark_age_hours', 'warn_above', 'consumer_class') }}) then 2
            else 1
        end) as status_rank
    from {{ ref('vw_migration_validation_watermarks') }}
    where chain = 'ethereum'
    group by chain
),

audit_findings as (
    -- vw_migration_validation_audit_findings has no `chain` column (audit grain is
    -- run_at + audit_name + severity); the Phase 1 ETH-only filter doesn't apply.
    -- View returns 0 rows in Phase 1 anyway (audit persistence not yet implemented).
    select
        current_date as run_date,
        'migration_validation.audit_findings' as signal_key,
        object_construct('universe', 'stablecoin', 'audit_name', audit_name) as grain_keys,
        sha1(concat_ws('|', 'stablecoin', coalesce(audit_name, ''))) as grain_keys_hash,
        cast(finding_count as float) as value,
        cast(null as float) as threshold_warn,
        cast(null as float) as threshold_fail,
        0 as status_rank
    from {{ ref('vw_migration_validation_audit_findings') }}
),

unioned as (
    select * from a_c_agreement
    union all select * from coverage_gap
    union all select * from null_rates
    union all select * from watermarks
    union all select * from audit_findings
)

select
    run_date,
    signal_key,
    grain_keys,
    grain_keys_hash,
    value,
    threshold_warn,
    threshold_fail,
    case status_rank
        when 3 then 'fail'
        when 2 then 'warn'
        when 1 then 'pass'
        else 'info'
    end as status
from unioned
