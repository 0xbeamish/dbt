{{ config(
    alias="agg_comparison_chain_contract_date",
    materialized="incremental",
    unique_key=["run_date", "block_date", "chain", "contract_address", "metric"],
    incremental_strategy="delete+insert",
    on_schema_change="append_new_columns",
    pre_hook="{% if is_incremental() %}delete from {{ this }} where run_date = current_date{% endif %}",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "comparison"]
) }}

{#
    Phase 1.5 comparison cube — contract-grain. Daily incremental.
    Wide-form pivot: one row per (run_date, block_date, chain, contract_address, metric)
    with legacy_value / nextgen_scrubbed_value / nextgen_raw_value / external_value as columns
    + paired diff/status.

    Source: UNION ALL of the 6 vw_comparison_<metric> views, then pivot by source to
    wide form. Three diff axes:
      - legacy vs scrubbed (primary A↔B axis): transfer-side metrics
      - legacy vs raw (diagnostic A↔C axis): every metric
      - scrubbed vs raw (diagnostic B↔C axis): transfer-side metrics
      - raw vs external (external sanity axis): only stablecoin_supply Phase 1.5
      - status_overall: transfer-side uses legacy_vs_scrubbed only; balance/external metrics
        use worst-of (legacy_vs_raw, raw_vs_external); 'fail' > 'warn' > 'pass' > 'info'

    Master plan §1.2 cube grain lock + §F-PARITY: parity_status column propagates
    from vw_comparison_<metric> per-row → agg cube row. UX renders unratified badge
    on pending_phase_2 metrics.

    Materialization — delete+insert over (run_date, metric, chain, contract_address).
    run_date = current_date at materialization time; the daily Dagster schedule appends
    today's snapshot. Daily cadence per master plan §6.

    Cross-ref: Lens V1 §3.2 + §4.2 (drill-down query pattern).
#}

with all_sources as (
    -- _p2p comparison view retired alongside the parity cube layer; _p2p flavor is sunset.
    select * from {{ ref('vw_comparison_stablecoin_transfer_volume_all') }}
    union all
    select * from {{ ref('vw_comparison_stablecoin_transfer_count') }}
    union all
    select * from {{ ref('vw_comparison_stablecoin_supply') }}
    union all
    select * from {{ ref('vw_comparison_stablecoin_dau') }}
    union all
    select * from {{ ref('vw_comparison_stablecoin_tokenholder_count') }}
    -- chain×token-grain pilot (Phase 1 of 4-PR flavor-pair initiative ratified
    -- 2026-05-20). Consumes agg_daily_evm_transfer_metrics_chain_contract paired
    -- `_raw` + `_scrubbed` columns directly — no consumer-side SUM-across-transfer_type.
    union all
    select * from {{ ref('vw_comparison_stablecoin_transfer_volume_chain_token') }}
    union all
    select * from {{ ref('vw_comparison_stablecoin_transfer_count_chain_token') }}
    union all
    select * from {{ ref('vw_comparison_stablecoin_dau_chain_token') }}
    -- symbol-grain (Phase 2 of 4-PR flavor-pair initiative). Consumes
    -- agg_daily_evm_transfer_metrics_symbol paired `_raw` + `_scrubbed` columns directly.
    -- Emits chain='ethereum' literal + per-contract contract_address — v1 ETH-only
    -- scope assumption (each symbol resolves 1:1 to a single (chain, contract)).
    -- Cross-chain expansion needs a key-shape revisit (Phase 3+ follow-up).
    union all
    select * from {{ ref('vw_comparison_stablecoin_transfer_volume_symbol') }}
    union all
    select * from {{ ref('vw_comparison_stablecoin_transfer_count_symbol') }}
    union all
    select * from {{ ref('vw_comparison_stablecoin_dau_symbol') }}
    -- Phase 4 (chain×transfer_type) views are STANDALONE per Chris ratify tg 6036 —
    -- the cube's natural grain (labeled_transfer_type) doesn't fit the SSOT's
    -- (block_date, chain, contract_address, metric) uniqueness contract without an
    -- encoding workaround that would conflate dimensions + commit future SSOT pivots
    -- to a coupling they'd have to unwind. Tracked at issue #5012 (SSOT-design
    -- followup). Same Option C precedent as Phase 3 by_entity (#4991) + issue #4990.
    --
    -- fees (chain-grain) is STANDALONE per the same Option C precedent (issue #4958).
    -- agg_daily_evm_fees_metrics_chain_asset_class has no contract_address column (gas fees are transaction-
    -- level, not contract-level); the SSOT key requires contract_address. A sentinel
    -- value would conflate the contract dimension. See vw_comparison_stablecoin_fees.sql.
),

-- Restrict the daily incremental to a small window. The views internally cap at
-- 90d trailing, but the cube only persists the most recent run_date per snapshot
-- to keep the daily delete+insert bounded. Backfills extend the window via the
-- usual delete+insert path on a one-off run.
latest_window as (
    select *
    from all_sources
    {% if is_incremental() %}
    where block_date >= dateadd('day', -7, current_date)
    {% endif %}
),

pivoted as (
    select
        block_date,
        chain,
        contract_address,
        metric,
        max(parity_status)        as parity_status,
        max(tolerance_relative)   as tolerance_relative,
        max(tolerance_absolute)   as tolerance_absolute,
        max(direction)            as direction,
        max(case when source = 'legacy'           then value end) as legacy_value,
        max(case when source = 'nextgen_scrubbed' then value end) as nextgen_scrubbed_value,
        max(case when source = 'nextgen_raw'      then value end) as nextgen_raw_value,
        max(case when source = 'external'         then value end) as external_value
    from latest_window
    group by 1, 2, 3, 4
),

-- Per-row threshold dispatch. The macro emits a CASE expression keyed on metric,
-- materialized once so Snowflake doesn't re-evaluate it across both diff axes.
with_thresholds as (
    select
        p.*,
        {{ build_threshold_case_expr('comparison', 'metrics', 'warn_relative',  'p.metric') }} as warn_relative,
        {{ build_threshold_case_expr('comparison', 'metrics', 'fail_relative',  'p.metric') }} as fail_relative,
        {{ build_threshold_case_expr('comparison', 'metrics', 'absolute_floor', 'p.metric') }} as abs_floor
    from pivoted p
),

with_diffs as (
    select
        block_date,
        chain,
        contract_address,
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

        -- Diagnostic A↔C axis: legacy vs raw nextgen
        -- NULL semantics: when either side is NULL, the arithmetic propagates
        -- NULL through abs() / `-` (verified JY 2026-05-11 SQL NULL-propagation
        -- trace). Status CASE below maps NULL → 'info' so downstream consumers
        -- see missing-side rows as info, not pass.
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

        -- Diagnostic B↔C axis: parity vs raw nextgen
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

        -- Secondary axis: nextgen vs external (only fires when external_value populated)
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
    from with_thresholds
)

select
    current_date::date as run_date,
    block_date,
    chain,
    contract_address,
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
    -- Transfer-side metrics headline A↔B only; A↔C and B↔C are diagnostics.
    -- Keep this metric list in sync with agg_comparison_chain_date status_overall.
    -- Balance/external metrics have no parity arm and keep the old worst-of axes.
    -- chain×token-grain pilot (Phase 1) + symbol-grain (Phase 2) variants share
    -- transfer-side semantic.
    case
        when metric in (
            'stablecoin_transfer_volume_all',
            'stablecoin_transfer_count',
            'stablecoin_dau',
            'stablecoin_transfer_volume_chain_token',
            'stablecoin_transfer_count_chain_token',
            'stablecoin_dau_chain_token',
            'stablecoin_transfer_volume_symbol',
            'stablecoin_transfer_count_symbol',
            'stablecoin_dau_symbol'
        ) then status_legacy_vs_scrubbed
        when status_legacy_vs_raw = 'fail' or status_raw_vs_external = 'fail' then 'fail'
        when status_legacy_vs_raw = 'warn' or status_raw_vs_external = 'warn' then 'warn'
        when status_legacy_vs_raw = 'pass' or status_raw_vs_external = 'pass' then 'pass'
        else 'info'
    end::varchar as status_overall
from with_diffs
