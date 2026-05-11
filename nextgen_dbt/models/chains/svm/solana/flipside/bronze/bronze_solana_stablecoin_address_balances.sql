-- depends_on: {{ ref('gold_protocol_contracts') }}
{% set lookback_days = get_lookback_days() %}

{# `bridge_has_rows` gates the source-CTE OR-clause for partition pruning per PR #4308.
   When true, the OR-clause is emitted (CTE widens to all-time history of detected
   contracts). When false, the OR-clause is dropped (steady-state — Snowflake prunes
   to the lookback-window partitions only, ~100x scan reduction vs the un-gated shape).

   Probe + fail-safe live in `is_bridge_populated` (closes #4358 extraction).
   Default-invert (closes #4363): the macro returns true on probe failure to
   preserve the OR-clause and avoid silent data loss when DELETE-side
   incremental_predicates still reach the bridge. #}
{% set bridge_has_rows = false %}
{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='solana_stablecoin_address_balances',
      bridge_table_name='_sc_ab_detected_contracts',
      log_header='SOLANA STABLECOIN ADDRESS BALANCES'
  ) }}
  {% set bridge_has_rows = is_bridge_populated('_sc_ab_detected_contracts') %}
{% endif %}

{{ config(
    alias="fact_stablecoin_address_balances",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_svm_stablecoin_pred_filter(lookback_days, 'block_date', '_sc_ab_detected_contracts')],
    snowflake_warehouse='NEXTGEN_SOLANA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SOLANA_SMALL', 'NEXTGEN_SOLANA_2XL')],
    post_hook=[
        "{{ set_clustering_key(['contract_address', 'block_date']) }}",
        "{{ update_metadata_recency('stablecoin_contracts', 'solana_stablecoin_address_balances', 'GOLD.PROTOCOLS_METADATA.protocol_contracts', enable_var='enable_stablecoin_detection') }}"
    ],
    full_refresh=var("allow_full_refresh_solana_address_balances", false),
    database="BRONZE",
    schema="SOLANA",
    group="solana"
) }}

{# Bronze layer: end-of-day stablecoin token balances + per-day flow decomposition,
   computed from Flipside FACT_TOKEN_BALANCES (per-tx pre/post-balance snapshots —
   authoritative SPL program state).

   SOURCE: raw_solana_token_balances over SOLANA_FLIPSIDE.CORE.FACT_TOKEN_BALANCES.
   One row per succeeded tx per touched token account. Balance + flow columns
   both derive from the same scan:

     balance               := last post_balance of the day (QUALIFY last-per-day)
     daily_net_flow_native := SUM(post_balance - pre_balance) per day
     daily_credits_native  := SUM of positive deltas
     daily_debits_native   := SUM of negative deltas (sign preserved)
     transfer_count        := count of balance-changing events

   This replaces the prior source (fact_token_daily_balances), which silently
   drops ~10% of USDC supply (~147K accounts, $1.2B) due to stale-but-nonzero
   accounts being excluded.

   WHY WE DON'T UNPIVOT TRANSFERS (earlier A2/A3 draft): SPL transfers only
   cover a fraction of balance-changing events — account close, rent refunds,
   Wrapped SOL wrap/unwrap, token-2022 fee extensions, etc. emit balance
   rows but don't appear in fact_transfers. Empirically, on one day for USDC,
   only ~1.5% of balance-changing addresses were present in the transfers set.
   post_balance - pre_balance captures everything and is grain-aligned with
   the balance backbone.

   OUTPUT CONTRACT: sparse — one row per (address, contract, block_date) where
   balance changed that day. Matches fact_evm_address_balances contract.
   Consumers resolve "balance on date D" via max(block_date) <= D + 1-row pick.

   ADDRESS CASE NOTE: Solana addresses are Base58 and case-sensitive. We
   preserve original case on account_address/mint. Joins to
   gold_protocol_contracts use lower() on both sides (dim lowercases
   addresses, #3873). #}

with stablecoin_contracts as (
    select contract_address
    from {{ ref('gold_protocol_contracts') }}
    where asset_class = 'stablecoin'
      and is_current = true
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'solana'
      and is_current = true
),

{# Single scan of raw_solana_token_balances. Filtered to:
     - succeeded tx only
     - excludes the incinerator burn-sentinel account (no meaningful balance state)
     - stablecoin mints only (inner join to stablecoin_contracts)
     - balance-changing events only (balance != pre_balance)
     - lookback window OR detected stablecoin contract #}
source_rows as (
    select
        r.block_timestamp,
        r.block_id,
        r.tx_index,
        r.block_date,
        r.account_address as address,
        r.mint            as contract_address,
        r.pre_balance,
        r.balance,
        r.owner,
        r.fact_token_balances_id
    from {{ ref('raw_solana_token_balances') }} r
    inner join stablecoin_contracts sc
        on lower(r.mint) = sc.contract_address
    where r.succeeded = true
      and r.account_address != '1nc1nerator11111111111111111111111111111111'
      and r.balance <> r.pre_balance
      and (
          {{ build_date_cte_filter(date_column='r.block_date', lookback_days=lookback_days) }}
          {% if bridge_has_rows %}
          OR lower(r.mint) IN (SELECT contract_address FROM _sc_ab_detected_contracts)
          {% endif %}
      )
),

{# Flow aggregation per (date, address, mint). post-pre is the exact balance
   change for each tx; summing per day gives credits/debits/net. #}
daily_flows as (
    select
        block_date,
        address,
        contract_address,
        sum(case when (balance - pre_balance) > 0 then (balance - pre_balance) else 0 end) as daily_credits_native,
        sum(case when (balance - pre_balance) < 0 then (balance - pre_balance) else 0 end) as daily_debits_native,
        sum(balance - pre_balance)                                                         as daily_net_flow_native,
        count(*)                                                                           as transfer_count
    from source_rows
    group by 1, 2, 3
),

{# End-of-day snapshot: last tx of the day carries authoritative state. #}
end_of_day as (
    select
        block_date,
        address,
        contract_address,
        balance,
        owner                    as owner_address,
        fact_token_balances_id   as source_unique_id_raw
    from source_rows
    qualify row_number() over (
        partition by block_date, address, contract_address
        order by block_timestamp desc, block_id desc, tx_index desc
    ) = 1
)

select
    b.block_date,
    b.address,
    b.contract_address,
    b.balance,
    f.daily_credits_native,
    f.daily_debits_native,
    f.daily_net_flow_native,
    f.transfer_count,
    b.owner_address,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside' as source_system,
    b.source_unique_id_raw as source_unique_id,
    md5(concat_ws('|',
        coalesce(b.address, ''),
        coalesce(b.contract_address, ''),
        coalesce(b.balance::varchar, ''),
        coalesce(b.owner_address, '')
    )) as source_row_hash,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from end_of_day b
inner join daily_flows f
    on b.block_date        = f.block_date
   and b.address           = f.address
   and b.contract_address  = f.contract_address
cross join chain_assignment c
