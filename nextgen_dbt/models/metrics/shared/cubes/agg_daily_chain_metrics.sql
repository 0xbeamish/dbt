-- metric_hash_version: v1
{# CROSS-CHAIN chain-rollup cube — one row per (block_date, chain) with
   chain-level liveness metrics (DAU, txns, fees_native, operations,
   ledgers, smart-contract activity). Replaces legacy `ez_<chain>_metrics`
   family in the root project; consumed by slice-6's rewrite of
   bam_models/all_chains_gas_dau_txns_by_chain.

   Pattern: per-chain CTE → UNION ALL → one row per (date, chain).
   Today: Stellar is the only leg. Other chains plug in by adding their
   own CTE (e.g., ethereum_metrics, solana_metrics) that emits the same
   column shape; non-applicable columns (classic_txns / soroban_txns /
   operations / active_contracts) emit NULL.

   ADDRESS CASE: per-VM. Stellar leg uses Base32 case-sensitive (no
   LOWER on from_address); EVM legs use lower(); etc. Each chain CTE
   handles its own normalization before the UNION.

   Q3 design choice (2026-05-18): cross-chain cube over per-chain cubes,
   mirroring EVM's per-VM token_transfer_metrics cube pattern where
   one cube unifies via UNION ALL.

   NOT in this cube (deferred — would need rolling-window):
     wau, mau, returning_users, new_users.

   NOT in this cube (Q1 design choice — no detection bridge):
     stablecoin-contract-driven backfill. Per-fact-table backfill via
     fully_backfill_chains works as standard. #}
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{# TODO(EVM-template parity): the EVM per-VM cubes gate their default
   chain list via `metrics_enabled_chains()` and auto-backfill new chains
   via `apply_metrics_chain_presence_detection`. This cube intentionally
   skips both because:
     (a) it's a CROSS-VM cube (lives at METRICS.SHARED.*) — no per-VM
         chain list to gate against. Each leg-CTE handles its own chain
         scope inline.
     (b) chain-rollup is single-leg today (Stellar). When the second
         leg (Ethereum / Solana / etc.) is added, evaluate whether to
         introduce a `chain_rollup_enabled_chains()` gate at that time.
   See nextgen_dbt/CLAUDE.md "Gate-macro lifecycle". #}

{{ config(
    alias="daily_chain_metrics",
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_date_pred_filter(
            lookback_days,
            fully_backfill_chains=fully_backfill_chains,
            only_run_chains=only_run_chains
        )
    ],
    cluster_by=["block_date", "chain"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_STELLAR_LARGE', 'NEXTGEN_STELLAR_2XL')],
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    full_refresh=var("allow_full_refresh_chain_metrics", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="SHARED",
    group="metrics_shared",
    tags=["metrics", "chain_rollup", "phase1", "protect_from_full_refresh"]
) }}

-- =============================================================================
-- STELLAR LEG
-- =============================================================================
with stellar_transactions as (
    select block_date, chain, artemis_chain_id, transaction_hash, is_soroban, fee_charged, resource_fee
    from {{ ref('gold_stellar_transactions') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
    {%- if only_run_chains|length > 0 %}
    and {{ build_chain_in_clause(only_run_chains) }}
    {%- endif %}
),

stellar_operations as (
    select block_date, chain, artemis_chain_id, from_address
    from {{ ref('gold_stellar_operations') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
    {%- if only_run_chains|length > 0 %}
    and {{ build_chain_in_clause(only_run_chains) }}
    {%- endif %}
),

stellar_ledgers as (
    select block_date, chain, artemis_chain_id
    from {{ ref('gold_stellar_ledgers') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
    {%- if only_run_chains|length > 0 %}
    and {{ build_chain_in_clause(only_run_chains) }}
    {%- endif %}
),

stellar_contract_events as (
    select block_date, chain, artemis_chain_id, contract_id
    from {{ ref('gold_stellar_contract_events') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
    {%- if only_run_chains|length > 0 %}
    and {{ build_chain_in_clause(only_run_chains) }}
    {%- endif %}
),

stellar_txn_agg as (
    select
        block_date, chain, artemis_chain_id,
        count(*) as txns,
        sum(case when is_soroban then 0 else 1 end) as classic_txns,
        sum(case when is_soroban then 1 else 0 end) as soroban_txns,
        sum(coalesce(fee_charged, 0) + coalesce(resource_fee, 0))::float as fees_native
    from stellar_transactions
    group by 1, 2, 3
),

stellar_op_agg as (
    -- Stellar Base32 case-sensitive — no LOWER() on from_address.
    select block_date, chain, artemis_chain_id,
           count(*) as operations,
           count(distinct from_address) as dau
    from stellar_operations
    group by 1, 2, 3
),

stellar_ledger_agg as (
    select block_date, chain, artemis_chain_id, count(*) as ledgers_closed
    from stellar_ledgers
    group by 1, 2, 3
),

stellar_contract_events_agg as (
    select block_date, chain, artemis_chain_id, count(distinct contract_id) as active_contracts
    from stellar_contract_events
    group by 1, 2, 3
),

stellar_metrics as (
    {# Anchor on ledger_agg (reviewer flag A3: every Stellar day closes ledgers
       at ~5–6s cadence regardless of transaction success; Soroban-only days
       with zero successful txs would silently drop if anchored on txn_agg).
       LEFT JOIN the other aggregations because they can be empty on days
       with zero classic/Soroban activity. #}
    select
        l.block_date,
        l.chain,
        l.artemis_chain_id,
        coalesce(o.dau, 0) as dau,
        coalesce(t.txns, 0) as txns,
        coalesce(t.classic_txns, 0) as classic_txns,
        coalesce(t.soroban_txns, 0) as soroban_txns,
        coalesce(t.fees_native, 0::float) as fees_native,
        coalesce(o.operations, 0) as operations,
        l.ledgers_closed,
        coalesce(c.active_contracts, 0) as active_contracts
    from stellar_ledger_agg l
    left join stellar_txn_agg t using (block_date, chain, artemis_chain_id)
    left join stellar_op_agg o using (block_date, chain, artemis_chain_id)
    left join stellar_contract_events_agg c using (block_date, chain, artemis_chain_id)
    {# A4 (reviewer): guard against NULL block_date upstream — would collide
       all NULL-date rows on metric_hash and let delete+insert lose rows.
       Defensive; Stellar shouldn't emit NULL block_date in practice. #}
    where l.block_date is not null
),

-- =============================================================================
-- FUTURE: ethereum_metrics, solana_metrics, etc. CTEs go here. Each emits the
--         same column shape; non-applicable columns (classic_txns, soroban_txns,
--         operations, active_contracts) emit NULL.
-- =============================================================================

unified as (
    select * from stellar_metrics
    -- union all select * from ethereum_metrics
    -- union all select * from solana_metrics
    -- ...
)

select
    block_date,
    chain,
    artemis_chain_id,

    dau,
    txns,
    classic_txns,
    soroban_txns,
    fees_native,
    operations,
    ledgers_closed,
    active_contracts,

    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(chain, ''),
        coalesce(artemis_chain_id, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(dau::varchar, '0'),
        coalesce(txns::varchar, '0'),
        coalesce(classic_txns::varchar, '0'),
        coalesce(soroban_txns::varchar, '0'),
        coalesce(fees_native::varchar, '0'),
        coalesce(operations::varchar, '0'),
        coalesce(ledgers_closed::varchar, '0'),
        coalesce(active_contracts::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from unified
