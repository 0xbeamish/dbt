{{ config(
    alias="agg_migration_validation_summary",
    materialized="incremental",
    unique_key=["run_date", "signal_key", "grain_keys_hash"],
    incremental_strategy="delete+insert",
    on_schema_change="append_new_columns",
    pre_hook="{% if is_incremental() %}delete from {{ this }} where run_date = current_date{% endif %}",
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
      - migration_validation.actual_legacy_vs_parity_drift
      - migration_validation.threshold_breach_summary
        (synthetic page-level aggregation; Path A dbt-side emission per cross-fleet
        alignment 2026-05-08 — keep dbt as single source of truth, hub stays a passive
        renderer.)

    Sub-keys (e.g. null_rate.amount_usd, watermark.cube_consumers, parity_drift.all)
    are rolled up at this layer via WORST-CASE STATUS — worst rank across sub-keys becomes
    the parent signal's status. status rank ordering: fail (3) > warn (2) > pass (1) > info (0).
    Grain: (run_date, universe, chain). Phase 1 universe is 'stablecoin', chain is 'ethereum'
    (multi-chain rollout is post-Phase-1 per the master plan ETH-only scope).

    Phase 1.5 wire-up: a_c_agreement + coverage_gap now emit real data (item 1+2 of the
    4 unwired KPI tiles dispatch 2026-05-08). audit_findings stays a 0-row stub until
    upstream PR #4088 (validate-stablecoin-contracts) lands the audit persistence target.

    parity_drift is intentionally NOT emitted as a signal_key — the new
    actual_legacy_vs_parity_drift signal is the A-vs-B replacement. The underlying
    legacy parity-cube diff view still materialises and is available for drill-down
    via direct query during the soak window.

    Threshold values flow through the `read_validation_threshold` /
    `build_threshold_case_expr` macros on the leaf signals; the rolled-up summary row's
    threshold_warn / threshold_fail are NULL for worst-case rollups (drill-down
    surfaces the per-sub-key thresholds via the underlying views).

    Cross-ref: master plan §11 + signal-shape fix dispatch 2026-05-08; lib/hub/signals.ts.
#}

with a_c_agreement as (
    select
        current_date as run_date,
        'migration_validation.a_c_agreement' as signal_key,
        object_construct('universe', universe, 'chain', chain) as grain_keys,
        sha1(concat_ws('|', universe, chain)) as grain_keys_hash,
        agreement_rate as value,
        cast(null as float) as threshold_warn,
        cast(null as float) as threshold_fail,
        case
            when agreement_rate is null then 0
            when agreement_rate < ({{ read_validation_threshold('migration_validation', 'a_c_agreement.stablecoin_universe', 'fail_below') }}) then 3
            when agreement_rate < ({{ read_validation_threshold('migration_validation', 'a_c_agreement.stablecoin_universe', 'warn_below') }}) then 2
            else 1
        end as status_rank
    from {{ ref('vw_migration_validation_a_c_agreement') }}
    where chain = 'ethereum'
      and block_date = (
          select max(block_date) from {{ ref('vw_migration_validation_a_c_agreement') }}
          where chain = 'ethereum'
      )
),

coverage_gap as (
    -- b_only / c_only counts from the FULL OUTER JOIN of legacy A path vs nextgen
    -- C path in vw_migration_validation_coverage_shape. Status is worst-of the
    -- two threshold checks: any single-side overcount in the warn/fail band
    -- raises the rollup verdict. value = max(b_only_count, c_only_count) so the
    -- chart engine can plot the worst-case-only count as a single number.
    select
        current_date as run_date,
        'migration_validation.coverage_gap' as signal_key,
        object_construct('universe', universe, 'chain', chain) as grain_keys,
        sha1(concat_ws('|', universe, chain)) as grain_keys_hash,
        greatest(coalesce(b_only_count, 0), coalesce(c_only_count, 0))::float as value,
        cast(null as float) as threshold_warn,
        cast(null as float) as threshold_fail,
        greatest(
            case
                when b_only_count is null then 0
                when b_only_count >= ({{ read_validation_threshold('migration_validation', 'coverage_gap.b_only', 'fail_above') }}) then 3
                when b_only_count >= ({{ read_validation_threshold('migration_validation', 'coverage_gap.b_only', 'warn_above') }}) then 2
                else 1
            end,
            case
                when c_only_count is null then 0
                when c_only_count >= ({{ read_validation_threshold('migration_validation', 'coverage_gap.c_only', 'fail_above') }}) then 3
                when c_only_count >= ({{ read_validation_threshold('migration_validation', 'coverage_gap.c_only', 'warn_above') }}) then 2
                else 1
            end
        ) as status_rank
    from {{ ref('vw_migration_validation_coverage_shape') }}
    where chain = 'ethereum'
      and block_date = (
          select max(block_date) from {{ ref('vw_migration_validation_coverage_shape') }}
          where chain = 'ethereum'
      )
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
    -- View returns 0 rows in Phase 1 anyway (audit persistence not yet implemented;
    -- blocked on upstream PR #4088 validate-stablecoin-contracts skill landing).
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

actual_legacy_vs_parity_token_transfer_rows as (
    select
        block_date,
        chain,
        metric,
        rel_diff_lg_parity,
        max(block_date) over (partition by chain) as max_block_date
    from {{ ref('vw_migration_validation_three_way_token_transfer') }}
    where chain = 'ethereum'
),

actual_legacy_vs_parity_dau_rows as (
    select
        block_date,
        chain,
        metric,
        rel_diff_lg_parity,
        max(block_date) over (partition by chain) as max_block_date
    from {{ ref('vw_migration_validation_three_way_dau') }}
    where chain = 'ethereum'
),

actual_legacy_vs_parity_drift_rows as (
    -- Windowed latest-date filters keep each heavy three-way view to one scan.
    select
        block_date,
        chain,
        metric,
        rel_diff_lg_parity
    from actual_legacy_vs_parity_token_transfer_rows
    where block_date = max_block_date

    union all

    select
        block_date,
        chain,
        metric,
        rel_diff_lg_parity
    from actual_legacy_vs_parity_dau_rows
    where block_date = max_block_date
),

actual_legacy_vs_parity_drift as (
    -- New dbt#4469 A-vs-B headline signal. The leaf rows are four metric
    -- subkeys; this summary emits the worst-status rollup only. A-vs-C and
    -- B-vs-C stay diagnostic in the two three-way drilldown views.
    select
        current_date as run_date,
        'migration_validation.actual_legacy_vs_parity_drift' as signal_key,
        object_construct('universe', 'stablecoin', 'chain', chain) as grain_keys,
        sha1(concat_ws('|', 'stablecoin', chain, 'actual_legacy_vs_parity_drift')) as grain_keys_hash,
        max(rel_diff_lg_parity) as value,
        cast(null as float) as threshold_warn,
        cast(null as float) as threshold_fail,
        max(case
            when rel_diff_lg_parity is null then 0
            when rel_diff_lg_parity > ({{ build_threshold_case_expr('migration_validation', 'actual_legacy_vs_parity_drift', 'fail_above', 'metric') }}) then 3
            when rel_diff_lg_parity > ({{ build_threshold_case_expr('migration_validation', 'actual_legacy_vs_parity_drift', 'warn_above', 'metric') }}) then 2
            else 1
        end) as status_rank
    from actual_legacy_vs_parity_drift_rows
    group by chain
),

-- Synthesize the page-level threshold_breach_summary signal by counting
-- warn+fail rows across the OTHER 6 sibling signals on the run_date. Computed
-- locally over the prior CTEs (no read of the downstream agg_quality_hub_summary
-- — that would be a circular dep). Path A dbt-side emission per cross-fleet
-- alignment 2026-05-08 (Erlich + Bolton): keep dbt as the single source of
-- truth for signal rows; hub renders the value + status as a normal tile.
sibling_signals as (
    select 'migration_validation.a_c_agreement'  as signal_key, status_rank from a_c_agreement
    union all
    select 'migration_validation.coverage_gap'   as signal_key, status_rank from coverage_gap
    union all
    select 'migration_validation.null_rates'     as signal_key, status_rank from null_rates
    union all
    select 'migration_validation.watermarks'     as signal_key, status_rank from watermarks
    union all
    select 'migration_validation.audit_findings' as signal_key, status_rank from audit_findings
    union all
    select 'migration_validation.actual_legacy_vs_parity_drift' as signal_key, status_rank from actual_legacy_vs_parity_drift
),

threshold_breach_summary as (
    select
        current_date as run_date,
        'migration_validation.threshold_breach_summary' as signal_key,
        object_construct('universe', 'all_signals_in_module') as grain_keys,
        sha1('migration_validation.threshold_breach_summary') as grain_keys_hash,
        sum(case when status_rank in (2, 3) then 1 else 0 end)::float as value,
        cast({{ read_validation_threshold('migration_validation', 'threshold_breach_summary', 'warn_above') }} as float) as threshold_warn,
        cast({{ read_validation_threshold('migration_validation', 'threshold_breach_summary', 'fail_above') }} as float) as threshold_fail,
        case
            when sum(case when status_rank in (2, 3) then 1 else 0 end)
                 >= ({{ read_validation_threshold('migration_validation', 'threshold_breach_summary', 'fail_above') }}) then 3
            when sum(case when status_rank in (2, 3) then 1 else 0 end)
                 >= ({{ read_validation_threshold('migration_validation', 'threshold_breach_summary', 'warn_above') }}) then 2
            when sum(case when status_rank in (2, 3) then 1 else 0 end) = 0 then 1
            else 1
        end as status_rank
    from sibling_signals
),

unioned as (
    select * from a_c_agreement
    union all select * from coverage_gap
    union all select * from null_rates
    union all select * from watermarks
    union all select * from audit_findings
    union all select * from actual_legacy_vs_parity_drift
    union all select * from threshold_breach_summary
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
