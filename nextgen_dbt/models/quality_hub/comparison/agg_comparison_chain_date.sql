{{ config(
    alias="agg_comparison_chain_date",
    materialized="incremental",
    unique_key=["run_date", "block_date", "chain", "metric"],
    incremental_strategy="delete+insert",
    on_schema_change="append_new_columns",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="ANALYTICS_XL",
    tags=["quality_hub", "comparison"]
) }}

{#
    Phase 1.5 comparison cube — chain-grain rollup. Daily incremental.
    Wide-form: one row per (run_date, block_date, chain, metric).

    Per-metric grain dispatch (master plan §1.6 hybrid + Lens V1 §3.2):
      - sum-additive metrics (transfer_volume_{all,p2p}, supply): roll up contract-grain
        rows via SUM. Diffs recomputed at chain grain (NOT inherited from contract diffs).
      - non-additive metrics (dau, tokenholder_count): COUNT(DISTINCT) at chain grain
        cannot be derived from contract-grain rows (cross-token wallet would double-count).
        Re-query each source at chain grain. Same legacy/nextgen sources as the per-metric
        contract-grain views, just GROUP BY (block_date, chain) instead of (block_date,
        chain, contract_address).

    Why agg_comparison_chain_contract_date can't roll this up directly: SUM(contract_value)
    is correct for sum-additive metrics; COUNT(DISTINCT) is not closed under SUM. The chain-
    grain DAU = COUNT(DISTINCT from_address) WHERE chain='ethereum' is a different cardinality
    set than SUM-of-per-contract-DAU.

    Materialization — delete+insert over (run_date, block_date, chain, metric). Daily snapshot
    appends today's row per the daily Dagster schedule.

    Cross-ref: Lens V1 §3.2 + §4.1 (chart-feed query pattern), master plan §1, §6.
#}

{%- set warn_dau          = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'warn_relative') %}
{%- set fail_dau          = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'fail_relative') %}
{%- set abs_dau           = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'absolute_floor') %}
{%- set parity_dau        = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'parity_status') %}
{%- set warn_holders      = read_validation_threshold('comparison', 'metrics.stablecoin_tokenholder_count', 'warn_relative') %}
{%- set fail_holders      = read_validation_threshold('comparison', 'metrics.stablecoin_tokenholder_count', 'fail_relative') %}
{%- set abs_holders       = read_validation_threshold('comparison', 'metrics.stablecoin_tokenholder_count', 'absolute_floor') %}
{%- set parity_holders    = read_validation_threshold('comparison', 'metrics.stablecoin_tokenholder_count', 'parity_status') %}

with stablecoin_universe as (
    {{ get_stablecoin_contracts('ethereum') }}
),

-- ===========================================================================
-- Sum-additive arm: transfer_volume_{all,p2p} + supply via contract-cube rollup
-- ===========================================================================
sum_additive as (
    select
        block_date,
        chain,
        metric,
        sum(legacy_value)            as legacy_value,
        sum(nextgen_value)           as nextgen_value,
        sum(external_value)          as external_value,
        max(parity_status)           as parity_status,
        max(tolerance_relative)      as tolerance_relative,
        max(tolerance_absolute)      as tolerance_absolute,
        max(direction)               as direction
    from {{ ref('agg_comparison_chain_contract_date') }}
    where metric in ('stablecoin_transfer_volume_all', 'stablecoin_transfer_volume_p2p', 'stablecoin_supply')
      and run_date = (select max(run_date) from {{ ref('agg_comparison_chain_contract_date') }})
      {% if is_incremental() %}
      and block_date >= dateadd('day', -7, current_date)
      {% endif %}
    group by 1, 2, 3
),

sum_additive_with_thresholds as (
    select
        sa.*,
        {{ build_threshold_case_expr('comparison', 'metrics', 'warn_relative',  'sa.metric') }} as warn_relative,
        {{ build_threshold_case_expr('comparison', 'metrics', 'fail_relative',  'sa.metric') }} as fail_relative,
        {{ build_threshold_case_expr('comparison', 'metrics', 'absolute_floor', 'sa.metric') }} as abs_floor
    from sum_additive sa
),

sum_additive_resolved as (
    select
        block_date,
        chain,
        metric,
        parity_status,
        tolerance_relative,
        tolerance_absolute,
        direction,
        legacy_value,
        nextgen_value,
        external_value,
        abs(coalesce(nextgen_value, 0) - coalesce(legacy_value, 0))::float as abs_diff_lg_nx,
        case
            when legacy_value is null or nextgen_value is null then null
            else abs(nextgen_value - legacy_value)
                 / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
        end::float as rel_diff_lg_nx,
        case
            when legacy_value is null or nextgen_value is null then 'info'
            when abs(nextgen_value - legacy_value) < abs_floor then 'pass'
            when abs(nextgen_value - legacy_value)
                 / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
                 >= fail_relative then 'fail'
            when abs(nextgen_value - legacy_value)
                 / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
                 >= warn_relative then 'warn'
            else 'pass'
        end::varchar as status_lg_nx,
        case
            when external_value is null or nextgen_value is null then null
            else abs(external_value - nextgen_value)
        end::float as abs_diff_nx_ext,
        case
            when external_value is null or nextgen_value is null then null
            else abs(external_value - nextgen_value)
                 / nullif(greatest(abs(external_value), abs(nextgen_value)), 0)
        end::float as rel_diff_nx_ext,
        case
            when external_value is null or nextgen_value is null then 'info'
            when abs(external_value - nextgen_value) < abs_floor then 'pass'
            when abs(external_value - nextgen_value)
                 / nullif(greatest(abs(external_value), abs(nextgen_value)), 0)
                 >= fail_relative then 'fail'
            when abs(external_value - nextgen_value)
                 / nullif(greatest(abs(external_value), abs(nextgen_value)), 0)
                 >= warn_relative then 'warn'
            else 'pass'
        end::varchar as status_nx_ext
    from sum_additive_with_thresholds
),

-- ===========================================================================
-- Non-additive arm: DAU at chain grain. unique_senders in the parity cube is
-- non-additive across labeled_transfer_type rows; SUM-of-per-contract-DAU would
-- over-count cross-contract wallets at chain grain. Re-derive from the labeled
-- view direct, mirroring vw_comparison_stablecoin_dau but with no contract GROUP
-- BY. Filters mirror apply_legacy_methodology_filters macro semantically — see
-- vw_comparison_stablecoin_dau which invokes the macro for the per-contract path.
--
-- Macro NOT invoked here (would require run_stablecoin_detection pre-hook to
-- populate the bridge table; per Lens V1 §6.4 comparison cubes ride upstream
-- watermarks, no own detection). Filters inlined verbatim from the macro source
-- of truth: nextgen_dbt/macros/comparison/apply_legacy_methodology_filters.sql.
-- LOCKSTEP: any change to the macro's filter semantics MUST update this CTE
-- in the same PR — methodology drift across the chain-grain and contract-grain
-- DAU paths corrupts comparison signals.
-- ===========================================================================

dau_legacy as (
    select
        date::date                          as block_date,
        'ethereum'                          as chain,
        count(distinct from_address)::float as value
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
    where date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
      {% if is_incremental() %}
      and date >= dateadd('day', -7, current_date)
      {% endif %}
    group by 1, 2
),

dau_nextgen as (
    select
        ttl.block_date                                                          as block_date,
        ttl.chain                                                               as chain,
        count(distinct ttl.from_address)::float                                 as value
    from {{ ref('vw_evm_token_transfers_labeled') }} ttl
    inner join stablecoin_universe u
        on lower(ttl.contract_address) = u.contract_address
    where ttl.chain = 'ethereum'
      and ttl.token_asset_class = 'stablecoin'
      and ttl.block_date >= dateadd('day', -90, current_date)
      -- Phase 1 (macro line 64): COALESCE-to-1 for missing prices, then NULL/zero
      -- amount filter. Stablecoin contracts where price is missing fall back to
      -- amount_native (waterfall_stablecoin_prices.sql:39 mirror).
      and coalesce(ttl.amount_usd, ttl.amount_native) is not null
      and coalesce(ttl.amount_usd, ttl.amount_native) > 0
      -- Phase 2a (macro line 99): self-transfer filter mirrors p2p_stablecoin_
      -- transfers.sql:111. Applied universally per ratify §6.4.
      and ttl.from_address != ttl.to_address
      -- Phase 2b (macro line 117): intra-CEX/intra-MM exclusion (same-app pairs
      -- only) mirrors legacy intra_cex_tx_filter. Applied universally per
      -- ratify §6.2 (Chris msg 1842).
      and not (
          coalesce(ttl.from_sub_category_id, '') in ('cex', 'market_maker')
          and coalesce(ttl.to_sub_category_id, '') in ('cex', 'market_maker')
          and ttl.from_application_id = ttl.to_application_id
          and ttl.from_application_id is not null
      )
      {% if is_incremental() %}
      and ttl.block_date >= dateadd('day', -7, current_date)
      {% endif %}
    group by 1, 2
),

dau_paired as (
    select
        coalesce(l.block_date, n.block_date) as block_date,
        coalesce(l.chain, n.chain)            as chain,
        'stablecoin_dau'::varchar             as metric,
        '{{ parity_dau }}'::varchar           as parity_status,
        {{ warn_dau }}::float                 as tolerance_relative,
        {{ abs_dau }}::float                  as tolerance_absolute,
        'bidirectional'::varchar              as direction,
        l.value                                as legacy_value,
        n.value                                as nextgen_value,
        cast(null as float)                    as external_value,
        abs(coalesce(n.value, 0) - coalesce(l.value, 0))::float as abs_diff_lg_nx,
        case
            when l.value is null or n.value is null then null
            else abs(n.value - l.value)
                 / nullif(greatest(abs(l.value), abs(n.value)), 0)
        end::float                             as rel_diff_lg_nx,
        case
            when l.value is null or n.value is null then 'info'
            when abs(n.value - l.value) < {{ abs_dau }} then 'pass'
            when abs(n.value - l.value)
                 / nullif(greatest(abs(l.value), abs(n.value)), 0)
                 >= {{ fail_dau }} then 'fail'
            when abs(n.value - l.value)
                 / nullif(greatest(abs(l.value), abs(n.value)), 0)
                 >= {{ warn_dau }} then 'warn'
            else 'pass'
        end::varchar                           as status_lg_nx,
        cast(null as float)                    as abs_diff_nx_ext,
        cast(null as float)                    as rel_diff_nx_ext,
        'info'::varchar                        as status_nx_ext
    from dau_legacy l
    full outer join dau_nextgen n
        on l.block_date = n.block_date and l.chain = n.chain
),

-- ===========================================================================
-- Non-additive arm: tokenholder_count at chain grain. Balance-side filter (per
-- vw_comparison_stablecoin_tokenholder_count file-header decision: inline filter,
-- no transfer-side macro applies on a balance snapshot).
-- ===========================================================================
holders_legacy as (
    select
        date::date                                                              as block_date,
        'ethereum'                                                              as chain,
        count(distinct case when stablecoin_supply > 0 then address end)::float as value
    from {{ source('LEGACY_PROD', 'agg_daily_stablecoin_breakdown_with_labels_silver') }}
    where date >= dateadd('day', -90, current_date)
      and chain = 'ethereum'
      and lower(contract_address) in (select contract_address from stablecoin_universe)
      {% if is_incremental() %}
      and date >= dateadd('day', -7, current_date)
      {% endif %}
    group by 1, 2
),

holders_nextgen as (
    select
        block_date                              as block_date,
        chain                                   as chain,
        count(distinct address)::float          as value
    from {{ ref('vw_evm_address_balances_labeled') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and balance_native > 0
      and block_date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
      {% if is_incremental() %}
      and block_date >= dateadd('day', -7, current_date)
      {% endif %}
    group by 1, 2
),

holders_paired as (
    select
        coalesce(l.block_date, n.block_date)    as block_date,
        coalesce(l.chain, n.chain)               as chain,
        'stablecoin_tokenholder_count'::varchar  as metric,
        '{{ parity_holders }}'::varchar          as parity_status,
        {{ warn_holders }}::float                as tolerance_relative,
        {{ abs_holders }}::float                 as tolerance_absolute,
        'bidirectional'::varchar                 as direction,
        l.value                                   as legacy_value,
        n.value                                   as nextgen_value,
        cast(null as float)                       as external_value,
        abs(coalesce(n.value, 0) - coalesce(l.value, 0))::float as abs_diff_lg_nx,
        case
            when l.value is null or n.value is null then null
            else abs(n.value - l.value)
                 / nullif(greatest(abs(l.value), abs(n.value)), 0)
        end::float                                as rel_diff_lg_nx,
        case
            when l.value is null or n.value is null then 'info'
            when abs(n.value - l.value) < {{ abs_holders }} then 'pass'
            when abs(n.value - l.value)
                 / nullif(greatest(abs(l.value), abs(n.value)), 0)
                 >= {{ fail_holders }} then 'fail'
            when abs(n.value - l.value)
                 / nullif(greatest(abs(l.value), abs(n.value)), 0)
                 >= {{ warn_holders }} then 'warn'
            else 'pass'
        end::varchar                              as status_lg_nx,
        cast(null as float)                       as abs_diff_nx_ext,
        cast(null as float)                       as rel_diff_nx_ext,
        'info'::varchar                           as status_nx_ext
    from holders_legacy l
    full outer join holders_nextgen n
        on l.block_date = n.block_date and l.chain = n.chain
)

select
    current_date::date  as run_date,
    block_date,
    chain,
    metric,
    parity_status,
    tolerance_relative,
    tolerance_absolute,
    direction,
    legacy_value,
    nextgen_value,
    external_value,
    abs_diff_lg_nx,
    rel_diff_lg_nx,
    status_lg_nx,
    abs_diff_nx_ext,
    rel_diff_nx_ext,
    status_nx_ext,
    case
        when status_lg_nx = 'fail' or status_nx_ext = 'fail' then 'fail'
        when status_lg_nx = 'warn' or status_nx_ext = 'warn' then 'warn'
        when status_lg_nx = 'pass' or status_nx_ext = 'pass' then 'pass'
        else 'info'
    end::varchar as status_overall
from sum_additive_resolved

union all

select
    current_date::date  as run_date,
    block_date, chain, metric, parity_status, tolerance_relative, tolerance_absolute,
    direction, legacy_value, nextgen_value, external_value,
    abs_diff_lg_nx, rel_diff_lg_nx, status_lg_nx,
    abs_diff_nx_ext, rel_diff_nx_ext, status_nx_ext,
    case
        when status_lg_nx = 'fail' or status_nx_ext = 'fail' then 'fail'
        when status_lg_nx = 'warn' or status_nx_ext = 'warn' then 'warn'
        when status_lg_nx = 'pass' or status_nx_ext = 'pass' then 'pass'
        else 'info'
    end::varchar as status_overall
from dau_paired

union all

select
    current_date::date  as run_date,
    block_date, chain, metric, parity_status, tolerance_relative, tolerance_absolute,
    direction, legacy_value, nextgen_value, external_value,
    abs_diff_lg_nx, rel_diff_lg_nx, status_lg_nx,
    abs_diff_nx_ext, rel_diff_nx_ext, status_nx_ext,
    case
        when status_lg_nx = 'fail' or status_nx_ext = 'fail' then 'fail'
        when status_lg_nx = 'warn' or status_nx_ext = 'warn' then 'warn'
        when status_lg_nx = 'pass' or status_nx_ext = 'pass' then 'pass'
        else 'info'
    end::varchar as status_overall
from holders_paired
