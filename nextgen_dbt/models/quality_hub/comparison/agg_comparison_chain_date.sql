{{ config(
    alias="agg_comparison_chain_date",
    materialized="incremental",
    unique_key=["run_date", "block_date", "chain", "metric"],
    incremental_strategy="delete+insert",
    on_schema_change="append_new_columns",
    pre_hook="{% if is_incremental() %}delete from {{ this }} where run_date = current_date{% endif %}",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "comparison"]
) }}

{#
    Phase 1.5 comparison cube — chain-grain rollup. Daily incremental.
    Wide-form: one row per (run_date, block_date, chain, metric).

    THIN — quality_hub principle #1 (compare-only, no re-derivation): per Chris tg 3631
    audit + Lumbergh tg 3632 violation triage. The non-additive arms (DAU, holder_count)
    previously re-derived against `vw_evm_token_transfers_labeled` and
    `vw_evm_address_balances_labeled` directly — that re-derivation has been moved to
    the metrics layer:
      - dau_nextgen_raw → SELECT unique_senders_raw FROM agg_daily_evm_transfer_metrics_chain_asset_class
        (existing chain-grain transfer cube; unique_senders_raw is COUNT(DISTINCT from_address) at
        chain grain across the full universe, deduplicated across contracts)
      - dau_nextgen_scrubbed → SELECT unique_senders_scrubbed FROM same cube (replaces the
        prior parity-cube arm — legacy `_all` filter chain applied at cube build time via the
        legacy_all_filter macro produces the same value the separate parity cube used to ship)
      - holders_nextgen_raw → SELECT total_holders FROM agg_daily_evm_supply_metrics_chain_asset_class
        (chain-grain supply cube; total_holders is COUNT(DISTINCT address) WHERE balance_native > 0
        deduplicated across contracts — full universe)
      - holders_nextgen_scrubbed → same cube — circulating_residual('holders') macro derives
        `total_holders - bridged_holders - treasury_holders - premint_holders - peg_stability_holders
        - wrap_mint_holders` at view time (component-enumeration redesign supersedes the prior
        `holder_count_scrubbed` flavor column).
      - holders_legacy / dau_legacy → still source legacy facts (LEGACY_PROD) since
        legacy has no chain-grain pre-aggregated table; the COUNT here IS the rollup
        from per-address legacy grain, not a re-computation. Acceptable per quality_hub
        principle (legacy is an external source, not a metric we control).

    Per-metric grain dispatch (master plan §1.6 hybrid + Lens V1 §3.2):
      - sum-additive metrics (transfer_volume_all, transfer_count, supply): roll up
        contract-grain rows via SUM. Diffs recomputed at chain grain (NOT inherited from
        contract diffs).
      - non-additive metrics (dau, tokenholder_count): COUNT(DISTINCT) at chain grain
        cannot be derived from contract-grain rows (cross-token wallet would double-count).
        Now sourced from chain-grain cubes per the thinning above.

    Why agg_comparison_chain_contract_date can't roll this up directly: SUM(contract_value)
    is correct for sum-additive metrics; COUNT(DISTINCT) is not closed under SUM. The chain-
    grain DAU = COUNT(DISTINCT from_address) WHERE chain='ethereum' is a different cardinality
    set than SUM-of-per-contract-DAU.

    Materialization — delete+insert over (run_date, block_date, chain, metric). Daily snapshot
    appends today's row per the daily Dagster schedule.

    Cross-ref: Lens V1 §3.2 + §4.1 (chart-feed query pattern), master plan §1, §6.
    Chris tg 3631-3635 (audit + parallel-PR ratify).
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
-- Sum-additive arm: transfer_volume_all, transfer_count + supply via
-- contract-cube rollup
-- ===========================================================================
sum_additive as (
    select
        block_date,
        chain,
        metric,
        sum(legacy_value)            as legacy_value,
        sum(nextgen_scrubbed_value)            as nextgen_scrubbed_value,
        sum(nextgen_raw_value)           as nextgen_raw_value,
        sum(external_value)          as external_value,
        max(parity_status)           as parity_status,
        max(tolerance_relative)      as tolerance_relative,
        max(tolerance_absolute)      as tolerance_absolute,
        max(direction)               as direction
    from {{ ref('agg_comparison_chain_contract_date') }}
    where metric in (
        'stablecoin_transfer_volume_all',
        'stablecoin_transfer_count',
        'stablecoin_supply'
    )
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
        nextgen_scrubbed_value,
        nextgen_raw_value,
        external_value,
        -- Primary A↔B axis: legacy vs parity. Only transfer-side metrics emit parity.
        abs(nextgen_scrubbed_value - legacy_value)::float as abs_diff_legacy_vs_scrubbed,
        (abs(nextgen_scrubbed_value - legacy_value)
            / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
        )::float as rel_diff_legacy_vs_scrubbed,
        case
            when legacy_value is null or nextgen_scrubbed_value is null then 'info'
            when abs(nextgen_scrubbed_value - legacy_value) < abs_floor then 'pass'
            when abs(nextgen_scrubbed_value - legacy_value)
                 / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
                 >= fail_relative then 'fail'
            when abs(nextgen_scrubbed_value - legacy_value)
                 / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
                 >= warn_relative then 'warn'
            else 'pass'
        end::varchar as status_legacy_vs_scrubbed,
        -- Diagnostic A↔C axis: legacy vs raw nextgen. NULL semantics propagate
        -- through abs() / `-`; status maps missing-side rows to info.
        abs(nextgen_raw_value - legacy_value)::float as abs_diff_legacy_vs_raw,
        (abs(nextgen_raw_value - legacy_value)
            / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
        )::float as rel_diff_legacy_vs_raw,
        case
            when legacy_value is null or nextgen_raw_value is null then 'info'
            when abs(nextgen_raw_value - legacy_value) < abs_floor then 'pass'
            when abs(nextgen_raw_value - legacy_value)
                 / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
                 >= fail_relative then 'fail'
            when abs(nextgen_raw_value - legacy_value)
                 / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
                 >= warn_relative then 'warn'
            else 'pass'
        end::varchar as status_legacy_vs_raw,
        -- Diagnostic B↔C axis: parity vs raw nextgen.
        abs(nextgen_raw_value - nextgen_scrubbed_value)::float as abs_diff_scrubbed_vs_raw,
        (abs(nextgen_raw_value - nextgen_scrubbed_value)
            / nullif(greatest(abs(nextgen_scrubbed_value), abs(nextgen_raw_value)), 0)
        )::float as rel_diff_scrubbed_vs_raw,
        case
            when nextgen_scrubbed_value is null or nextgen_raw_value is null then 'info'
            when abs(nextgen_raw_value - nextgen_scrubbed_value) < abs_floor then 'pass'
            when abs(nextgen_raw_value - nextgen_scrubbed_value)
                 / nullif(greatest(abs(nextgen_scrubbed_value), abs(nextgen_raw_value)), 0)
                 >= fail_relative then 'fail'
            when abs(nextgen_raw_value - nextgen_scrubbed_value)
                 / nullif(greatest(abs(nextgen_scrubbed_value), abs(nextgen_raw_value)), 0)
                 >= warn_relative then 'warn'
            else 'pass'
        end::varchar as status_scrubbed_vs_raw,
        abs(external_value - nextgen_raw_value)::float as abs_diff_raw_vs_external,
        (abs(external_value - nextgen_raw_value)
            / nullif(greatest(abs(external_value), abs(nextgen_raw_value)), 0)
        )::float as rel_diff_raw_vs_external,
        case
            when external_value is null or nextgen_raw_value is null then 'info'
            when abs(external_value - nextgen_raw_value) < abs_floor then 'pass'
            when abs(external_value - nextgen_raw_value)
                 / nullif(greatest(abs(external_value), abs(nextgen_raw_value)), 0)
                 >= fail_relative then 'fail'
            when abs(external_value - nextgen_raw_value)
                 / nullif(greatest(abs(external_value), abs(nextgen_raw_value)), 0)
                 >= warn_relative then 'warn'
            else 'pass'
        end::varchar as status_raw_vs_external
    from sum_additive_with_thresholds
),

-- ===========================================================================
-- Non-additive arm: DAU at chain grain.
--
-- Two arms SOURCED FROM CUBES / pre-aggregated tables:
--   - dau_nextgen → agg_daily_evm_transfer_metrics_chain_asset_class.unique_senders_raw
--     (full universe) and unique_senders_scrubbed (legacy `_all` filter baked in
--     via the cube's CASE-WHEN at source-CTE — wide-cube cutover replaced the
--     separate parity_* siblings).
--   - dau_legacy → LEGACY_PROD facts (no chain-grain pre-aggregated source
--     exists, so the COUNT here IS the rollup from per-address legacy grain,
--     not a re-computation under quality_hub control — acceptable).
--
-- Methodology drift on the legacy-filter arm is now contained inside the
-- production cube — any change to `legacy_all_filter` semantics propagates
-- through the `_scrubbed` column on the cube. The retired parity_* sibling
-- cubes are no longer in the dau arm; the comparison axis is now
-- legacy ↔ scrubbed via the cube's paired columns.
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

{# ===========================================================================
   Scope note for the cube-sourced non-additive arms below (dau_parity,
   dau_nextgen, holders_nextgen) — Porter Round 2 S3:

   The pre-thinning CTEs joined `stablecoin_universe` (from get_stablecoin_contracts)
   to restrict to the comparison universe's per-contract scope. The cube-sourced
   CTEs do NOT re-apply that filter — the upstream chain-grain cubes
   (agg_daily_evm_transfer_metrics_chain_asset_class + agg_daily_evm_supply_metrics_chain_asset_class —
   parity siblings retired in the wide-cube cutover; their surface is now the `_scrubbed`
   column on the production cube) all carry the v1 cheat filter
   `WHERE token_asset_class = 'stablecoin'` at build time, and the comparison
   universe is exactly the set of stablecoin contracts. On v1 scope the two
   filters are identical; SELECTing `token_asset_class = 'stablecoin'` from the
   cube and filtering on stablecoin_universe produce identical chain-grain
   COUNT(DISTINCT) cardinalities.

   DIVERGENCE RISK (v2+, surfaced as a follow-up):
   If the comparison universe is ever scoped narrower than the cube's
   asset_class cheat filter (e.g. universe excludes a new stablecoin contract
   that the cube already includes), the chain-grain comparison will silently
   widen relative to the contract-grain comparison views. Mitigation: when
   either side narrows scope, audit this file's chain-grain CTEs and add an
   explicit universe-bound filter if needed. Tracked in the dim catalog
   reconciliation playbook (post-v1 scope expansion checklist).

   Sum-additive arm (transfer_volume / transfer_count / supply) above is NOT
   affected — it rolls up from agg_comparison_chain_contract_date which retains
   the per-contract universe scope at the contract-grain layer.
   =========================================================================== #}
dau_nextgen_scrubbed as (
    -- THIN: SELECT unique_senders_scrubbed from agg_daily_evm_transfer_metrics_chain_asset_class.
    -- Replaces the retired parity cube path — same cube, paired `_scrubbed` column
    -- with legacy `_all` arm filter set + mint/burn exclusion baked in at chain-grain.
    select
        block_date,
        chain,
        unique_senders_scrubbed::float as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_asset_class') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -90, current_date)
      {% if is_incremental() %}
      and block_date >= dateadd('day', -7, current_date)
      {% endif %}
),

dau_nextgen_all as (
    -- THIN: SELECT unique_senders_raw from the same wide cube (raw flow, no filters).
    select
        block_date,
        chain,
        unique_senders_raw::float as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_asset_class') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -90, current_date)
      {% if is_incremental() %}
      and block_date >= dateadd('day', -7, current_date)
      {% endif %}
),

dau_keys as (
    select block_date, chain from dau_legacy
    union
    select block_date, chain from dau_nextgen_scrubbed
    union
    select block_date, chain from dau_nextgen_all
),

dau_paired as (
    select
        k.block_date                           as block_date,
        k.chain                                as chain,
        'stablecoin_dau'::varchar             as metric,
        '{{ parity_dau }}'::varchar           as parity_status,
        {{ warn_dau }}::float                 as tolerance_relative,
        {{ abs_dau }}::float                  as tolerance_absolute,
        'bidirectional'::varchar              as direction,
        l.value                                as legacy_value,
        p.value                                as nextgen_scrubbed_value,
        n.value                                as nextgen_raw_value,
        cast(null as float)                    as external_value,
        -- Primary A↔B axis: legacy vs parity.
        abs(p.value - l.value)::float          as abs_diff_legacy_vs_scrubbed,
        (abs(p.value - l.value)
            / nullif(greatest(abs(l.value), abs(p.value)), 0)
        )::float                               as rel_diff_legacy_vs_scrubbed,
        case
            when l.value is null or p.value is null then 'info'
            when abs(p.value - l.value) < {{ abs_dau }} then 'pass'
            when abs(p.value - l.value)
                 / nullif(greatest(abs(l.value), abs(p.value)), 0)
                 >= {{ fail_dau }} then 'fail'
            when abs(p.value - l.value)
                 / nullif(greatest(abs(l.value), abs(p.value)), 0)
                 >= {{ warn_dau }} then 'warn'
            else 'pass'
        end::varchar                           as status_legacy_vs_scrubbed,
        -- Diagnostic A↔C axis: legacy vs raw nextgen.
        abs(n.value - l.value)::float          as abs_diff_legacy_vs_raw,
        (abs(n.value - l.value)
            / nullif(greatest(abs(l.value), abs(n.value)), 0)
        )::float                               as rel_diff_legacy_vs_raw,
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
        end::varchar                           as status_legacy_vs_raw,
        -- Diagnostic B↔C axis: parity vs raw nextgen.
        abs(n.value - p.value)::float          as abs_diff_scrubbed_vs_raw,
        (abs(n.value - p.value)
            / nullif(greatest(abs(p.value), abs(n.value)), 0)
        )::float                               as rel_diff_scrubbed_vs_raw,
        case
            when p.value is null or n.value is null then 'info'
            when abs(n.value - p.value) < {{ abs_dau }} then 'pass'
            when abs(n.value - p.value)
                 / nullif(greatest(abs(p.value), abs(n.value)), 0)
                 >= {{ fail_dau }} then 'fail'
            when abs(n.value - p.value)
                 / nullif(greatest(abs(p.value), abs(n.value)), 0)
                 >= {{ warn_dau }} then 'warn'
            else 'pass'
        end::varchar                           as status_scrubbed_vs_raw,
        cast(null as float)                    as abs_diff_raw_vs_external,
        cast(null as float)                    as rel_diff_raw_vs_external,
        'info'::varchar                        as status_raw_vs_external
    from dau_keys k
    left join dau_legacy l
        on k.block_date = l.block_date and k.chain = l.chain
    left join dau_nextgen_scrubbed p
        on k.block_date = p.block_date and k.chain = p.chain
    left join dau_nextgen_all n
        on k.block_date = n.block_date and k.chain = n.chain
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

holders_nextgen_scrubbed as (
    -- Derives circulating_holders at view layer as total - (bridged + treasury + premint + peg_stability)
    -- per the component-enumeration redesign (2026-05-20). Replaces the prior Fork C5 umbrella
    -- read on holder_count_scrubbed — the 4-component decomposition makes the legacy-parity
    -- exclusion-set explicit. See documentation/decisions/2026-05-20-supply-holders-component-enumeration.md.
    select
        block_date,
        chain,
        {{ circulating_residual('holders') }}::float as value
    from {{ ref('agg_daily_evm_supply_metrics_chain_asset_class') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -90, current_date)
      {% if is_incremental() %}
      and block_date >= dateadd('day', -7, current_date)
      {% endif %}
),

holders_nextgen_all as (
    -- Total chain-grain holder count from the same wide cube (post-2026-05-20: rename of holder_count_raw).
    select
        block_date,
        chain,
        total_holders::float as value
    from {{ ref('agg_daily_evm_supply_metrics_chain_asset_class') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -90, current_date)
      {% if is_incremental() %}
      and block_date >= dateadd('day', -7, current_date)
      {% endif %}
),

holders_paired as (
    select
        coalesce(l.block_date, ns.block_date, na.block_date)  as block_date,
        coalesce(l.chain, ns.chain, na.chain)                 as chain,
        'stablecoin_tokenholder_count'::varchar               as metric,
        '{{ parity_holders }}'::varchar                       as parity_status,
        {{ warn_holders }}::float                             as tolerance_relative,
        {{ abs_holders }}::float                              as tolerance_absolute,
        'bidirectional'::varchar                              as direction,
        l.value                                                as legacy_value,
        ns.value                                               as nextgen_scrubbed_value,
        na.value                                               as nextgen_raw_value,
        cast(null as float)                                    as external_value,
        -- Primary A↔B axis: legacy vs nextgen_scrubbed (Fork C5 umbrella).
        abs(ns.value - l.value)::float                         as abs_diff_legacy_vs_scrubbed,
        (abs(ns.value - l.value)
            / nullif(greatest(abs(l.value), abs(ns.value)), 0)
        )::float                                               as rel_diff_legacy_vs_scrubbed,
        case
            when l.value is null or ns.value is null then 'info'
            when abs(ns.value - l.value) < {{ abs_holders }} then 'pass'
            when abs(ns.value - l.value)
                 / nullif(greatest(abs(l.value), abs(ns.value)), 0)
                 >= {{ fail_holders }} then 'fail'
            when abs(ns.value - l.value)
                 / nullif(greatest(abs(l.value), abs(ns.value)), 0)
                 >= {{ warn_holders }} then 'warn'
            else 'pass'
        end::varchar                                           as status_legacy_vs_scrubbed,
        -- Diagnostic A↔C axis: legacy vs nextgen_all.
        abs(na.value - l.value)::float                         as abs_diff_legacy_vs_raw,
        (abs(na.value - l.value)
            / nullif(greatest(abs(l.value), abs(na.value)), 0)
        )::float                                               as rel_diff_legacy_vs_raw,
        case
            when l.value is null or na.value is null then 'info'
            when abs(na.value - l.value) < {{ abs_holders }} then 'pass'
            when abs(na.value - l.value)
                 / nullif(greatest(abs(l.value), abs(na.value)), 0)
                 >= {{ fail_holders }} then 'fail'
            when abs(na.value - l.value)
                 / nullif(greatest(abs(l.value), abs(na.value)), 0)
                 >= {{ warn_holders }} then 'warn'
            else 'pass'
        end::varchar                                           as status_legacy_vs_raw,
        -- Diagnostic B↔C axis: nextgen_scrubbed vs nextgen_all.
        abs(na.value - ns.value)::float                        as abs_diff_scrubbed_vs_raw,
        (abs(na.value - ns.value)
            / nullif(greatest(abs(ns.value), abs(na.value)), 0)
        )::float                                               as rel_diff_scrubbed_vs_raw,
        case
            when ns.value is null or na.value is null then 'info'
            else 'info'
        end::varchar                                           as status_scrubbed_vs_raw,
        cast(null as float)                                    as abs_diff_raw_vs_external,
        cast(null as float)                                    as rel_diff_raw_vs_external,
        'info'::varchar                                        as status_raw_vs_external
    from holders_legacy l
    full outer join holders_nextgen_scrubbed ns
        on l.block_date = ns.block_date and l.chain = ns.chain
    full outer join holders_nextgen_all na
        on coalesce(l.block_date, ns.block_date) = na.block_date
       and coalesce(l.chain, ns.chain) = na.chain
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
    nextgen_scrubbed_value,
    nextgen_raw_value,
    external_value,
    abs_diff_legacy_vs_scrubbed,
    rel_diff_legacy_vs_scrubbed,
    status_legacy_vs_scrubbed,
    abs_diff_legacy_vs_raw,
    rel_diff_legacy_vs_raw,
    status_legacy_vs_raw,
    abs_diff_scrubbed_vs_raw,
    rel_diff_scrubbed_vs_raw,
    status_scrubbed_vs_raw,
    abs_diff_raw_vs_external,
    rel_diff_raw_vs_external,
    status_raw_vs_external,
    -- Transfer-side metrics headline A-vs-B only. Keep this metric list in sync
    -- with the other status_overall CASE in this file and contract-grain agg.
    case
        when metric in (
            'stablecoin_transfer_volume_all',
            'stablecoin_transfer_count',
            'stablecoin_dau'
        ) then status_legacy_vs_scrubbed
        when status_legacy_vs_raw = 'fail' or status_raw_vs_external = 'fail' then 'fail'
        when status_legacy_vs_raw = 'warn' or status_raw_vs_external = 'warn' then 'warn'
        when status_legacy_vs_raw = 'pass' or status_raw_vs_external = 'pass' then 'pass'
        else 'info'
    end::varchar as status_overall
from sum_additive_resolved

union all

select
    current_date::date  as run_date,
    block_date, chain, metric, parity_status, tolerance_relative, tolerance_absolute,
    direction, legacy_value, nextgen_scrubbed_value, nextgen_raw_value, external_value,
    abs_diff_legacy_vs_scrubbed, rel_diff_legacy_vs_scrubbed, status_legacy_vs_scrubbed,
    abs_diff_legacy_vs_raw, rel_diff_legacy_vs_raw, status_legacy_vs_raw,
    abs_diff_scrubbed_vs_raw, rel_diff_scrubbed_vs_raw, status_scrubbed_vs_raw,
    abs_diff_raw_vs_external, rel_diff_raw_vs_external, status_raw_vs_external,
    -- Transfer-side metrics headline A-vs-B only. Keep this metric list in sync
    -- with the other status_overall CASE in this file and contract-grain agg.
    case
        when metric in (
            'stablecoin_transfer_volume_all',
            'stablecoin_transfer_count',
            'stablecoin_dau'
        ) then status_legacy_vs_scrubbed
        when status_legacy_vs_raw = 'fail' or status_raw_vs_external = 'fail' then 'fail'
        when status_legacy_vs_raw = 'warn' or status_raw_vs_external = 'warn' then 'warn'
        when status_legacy_vs_raw = 'pass' or status_raw_vs_external = 'pass' then 'pass'
        else 'info'
    end::varchar as status_overall
from dau_paired

union all

select
    current_date::date  as run_date,
    block_date, chain, metric, parity_status, tolerance_relative, tolerance_absolute,
    direction, legacy_value, nextgen_scrubbed_value, nextgen_raw_value, external_value,
    abs_diff_legacy_vs_scrubbed, rel_diff_legacy_vs_scrubbed, status_legacy_vs_scrubbed,
    abs_diff_legacy_vs_raw, rel_diff_legacy_vs_raw, status_legacy_vs_raw,
    abs_diff_scrubbed_vs_raw, rel_diff_scrubbed_vs_raw, status_scrubbed_vs_raw,
    abs_diff_raw_vs_external, rel_diff_raw_vs_external, status_raw_vs_external,
    case
        when status_legacy_vs_raw = 'fail' or status_raw_vs_external = 'fail' then 'fail'
        when status_legacy_vs_raw = 'warn' or status_raw_vs_external = 'warn' then 'warn'
        when status_legacy_vs_raw = 'pass' or status_raw_vs_external = 'pass' then 'pass'
        else 'info'
    end::varchar as status_overall
from holders_paired
