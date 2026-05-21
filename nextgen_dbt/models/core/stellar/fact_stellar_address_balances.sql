-- depends_on: {{ ref('fact_stellar_token_transfers') }}

{# ============================================================================
   GOLD.STELLAR.FACT_STELLAR_ADDRESS_BALANCES — reconstructed running balances.

   Mirrors fact_evm_address_balances: unpivots fact_stellar_token_transfers
   into credit/debit flows, aggregates daily, carries forward prior balance
   from before the lookback window, then SUM() OVER() for running balance.

   Stellar-specific differences from EVM:

   1. No zero-address sentinel. EVM uses 0x000...0 to denote mint/burn
      transfers; the unpivot CTE filters those out (no real address gets a
      credit/debit). Stellar emits mint/burn rows with `from_address IS NULL`
      (mint) or `to_address IS NULL` (burn) — handled by IS NOT NULL filter
      on each side of the unpivot, so only the "real" address gets a flow.

   2. No amount_raw. EVM bronze stores raw integer (pre-decimals) and the
      reconstruction operates on amount_raw::float. Stellar bronze stores
      `amount` (decimal-adjusted at source — SDF pre-applies asset decimals
      via sdf_marts.token_transfers). Reconstruction uses `amount::float`
      directly; emits balance_native (decimal-adjusted), no balance_raw.

   3. LiquidityPool + ClaimableBalance: SDF emits separate token_transfers
      rows per asset affected per operation. LP deposit credits LP token +
      debits underlying assets to the source account (multiple rows). LP
      withdrawal debits LP token + credits underlying assets. ClaimableBalance
      create debits source + credits a B-prefixed pseudo-address;
      ClaimableBalance claim debits B-prefixed + credits destination.
      Each row is a normal credit/debit; the unpivot handles them uniformly.

   4. No backfill targets bridge (Q1 design choice 2026-05-18 — Stellar has
      no SCD2 event dim to detect changes against). Pred filter uses the
      standard build_chain_date_pred_filter (date + chain scope only).

   5. No detection logging block — no detection running.

   TYPING: amount is decimal-adjusted FLOAT from SDF. Cumulative sums for
   adversarial supply will degrade gracefully (FLOAT range ~10^308, ~15-17
   sig figs); exact for every legitimate asset (XLM total supply ~5×10^10).
   ============================================================================ #}

{# --- Variable initialization --- #}
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_stellar_address_balances", false) %}
{% set lookback_days = 3 if (_protected and _raw_lookback is none) else _raw_lookback %}
{% set fully_backfill_chains = require_chain_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_chain_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{{ config(
    materialized="incremental",
    unique_key=["artemis_chain_id", "address", "contract_address", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_date_pred_filter(
            lookback_days,
            fully_backfill_chains=fully_backfill_chains,
            only_run_chains=only_run_chains
        )
    ],
    post_hook=[
        "{{ set_clustering_key(['block_date', 'artemis_chain_id', 'address', 'contract_address']) }}"
    ],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_STELLAR_LARGE', 'NEXTGEN_STELLAR_2XL')],
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    full_refresh=var("allow_full_refresh_stellar_address_balances", false),
    tags=["stellar_core", "protect_from_full_refresh"],
    database="GOLD",
    schema="STELLAR",
    group="stellar_core"
) }}

with source_transfers as (
    select
        artemis_chain_id, chain, vm_type, block_date,
        from_address, to_address, contract_address, amount
    from {{ ref('fact_stellar_token_transfers') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
    {%- if only_run_chains|length > 0 %}
    and {{ build_chain_in_clause(only_run_chains) }}
    {%- endif %}
),

-- Unpivot transfers into credit (to_address gains) + debit (from_address loses) flows.
-- IS NOT NULL filter handles Stellar mint (from NULL → only credit emitted) +
-- burn/clawback (to NULL → only debit emitted). LP + ClaimableBalance rows are
-- normal credits/debits — SDF emits one row per asset affected per operation.
transfer_flows as (
    select
        artemis_chain_id, chain, vm_type, block_date,
        to_address as address, contract_address,
        amount::float as flow_native,
        1 as xfer_count
    from source_transfers
    where to_address is not null

    union all

    select
        artemis_chain_id, chain, vm_type, block_date,
        from_address as address, contract_address,
        -1 * amount::float as flow_native,
        1 as xfer_count
    from source_transfers
    where from_address is not null
),

daily_flows as (
    select
        artemis_chain_id, chain, vm_type, block_date, address, contract_address,
        sum(case when flow_native > 0 then flow_native else 0 end) as daily_credits_native,
        sum(case when flow_native < 0 then flow_native else 0 end) as daily_debits_native,
        sum(flow_native) as daily_net_flow_native,
        sum(xfer_count) as transfer_count
    from transfer_flows
    group by 1, 2, 3, 4, 5, 6
),

{% if is_incremental() %}
-- Carry forward: latest balance from BEFORE the lookback window for each
-- active (address, contract). Backfill chains are excluded — they're
-- recomputed from genesis when forced.
prior_balances as (
    select
        this.artemis_chain_id, this.address, this.contract_address,
        max_by(this.balance_native, this.block_date) as prior_balance_native
    from {{ this }} this
    inner join (
        select distinct artemis_chain_id, address, contract_address
        from daily_flows
    ) active
        on this.artemis_chain_id = active.artemis_chain_id
        and this.address = active.address
        and this.contract_address = active.contract_address
    {# Anchor on the EARLIEST block_date actually in daily_flows, not on
       wall-clock today. Reviewer flag PR #4591 finding #1: anchoring on
       sysdate()::date - lookback gives wrong-prior values during backfill
       (e.g., a backfill that processes 2024 data with a sysdate anchor
       pulls a prior_balance from 2026 — AFTER all the backfill rows, not
       before). Using min(block_date) - 1 anchors at the correct partition
       edge regardless of when the run executes. #}
    where this.block_date < (select dateadd(day, -1, min(block_date)) from daily_flows)
        {%- if fully_backfill_chains|length > 0 %}
        and not ({{ build_chain_in_clause(fully_backfill_chains, table_alias='this') }})
        {%- endif %}
    group by 1, 2, 3
),
{% endif %}

final_balances as (
    select
        df.artemis_chain_id, df.chain, df.vm_type, df.block_date,
        df.address, df.contract_address,
        df.daily_credits_native, df.daily_debits_native, df.daily_net_flow_native,
        df.transfer_count,
        {% if is_incremental() %}
        coalesce(pb.prior_balance_native, 0) +
        {% endif %}
        sum(df.daily_net_flow_native) over (
            partition by df.artemis_chain_id, df.address, df.contract_address
            order by df.block_date
            rows unbounded preceding
        ) as balance_native
    from daily_flows df
    {% if is_incremental() %}
    left join prior_balances pb
        on df.artemis_chain_id = pb.artemis_chain_id
        and df.address = pb.address
        and df.contract_address = pb.contract_address
    {% endif %}
)

select * from final_balances
