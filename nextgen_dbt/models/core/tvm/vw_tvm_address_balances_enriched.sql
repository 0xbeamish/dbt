{# Disabled until fact_tvm_address_balances is materialized in prod.
   GOLD.TVM.ADDRESS_BALANCES never existed; CREATE VIEW fails on Snowflake
   DDL validation. Re-enable when the Dagster TVM address-balances job ships.
   Tracking: https://github.com/artemis-xyz/dbt/issues/4809 #}
{{ config(
    enabled=false,
    alias="vw_address_balances_enriched",
    materialized="view",
    database="GOLD",
    schema="TVM",
    snowflake_warehouse='NEXTGEN_TON_LARGE',
    group="tvm_core"
) }}

{# Enriched address balances view — pricing + token identity + reserve flags.

   Joins fact_tvm_address_balances to:
     1. vw_coingecko_daily_token_observations_by_chain
        (nextgen_dbt/models/dimensions/coingecko/token_prices/gold/) →
        price_usd / token_symbol per (price_date, chain, contract).
     2. gold_protocol_contracts (pc_token) on contract_address →
        token identity (symbol, asset_class, protocol_code, contract_type)
     3. gold_protocol_contracts (pc_addr) on address →
        is_reserve_for_this_token dim flag

   COLUMN MODEL vs EVM:
     EVM enriched view computes balance_native by dividing balance_raw
     by pow(10, decimals). TVM amounts are already decimal-adjusted at
     bronze (NUMBER(38,18)), so balance_native is on the BASE table,
     and this view only needs to add the pricing layer (_usd) and the
     dim flags. No coingecko_contract_metadata or enforced_token_decimals
     join needed.

   ADDRESS CASE: TVM contract_address / address are case-preserving on
   the fact table (UPPERCASE hex `0:HEX...` today). gold_protocol_contracts
   is lowercased at bronze. All protocol_contracts joins use
   lower(ab.<col>) at the boundary; the new pricing view's
   contract_address (sourced from gold_coingecko_token_contracts) is
   also lowercased. Fact-side columns are preserved.

   This is an address:date:token:balance dataset with token identity and
   reserve flags materialized at the view. Consumers decide how to USE
   the flags (e.g., exclude reserves from circulating supply). #}

select
    -- BASE TABLE COLUMNS (pass through, balance is already _native)
    ab.chain,
    ab.artemis_chain_id,
    ab.vm_type,
    ab.block_date,
    ab.address,
    ab.contract_address,
    ab.daily_credits_native,
    ab.daily_debits_native,
    ab.daily_net_flow_native,
    ab.balance_native,
    ab.transfer_count,

    -- PRICING (USD = native * daily price)
    ab.balance_native * p.price_usd as balance_usd,
    ab.daily_credits_native * p.price_usd as daily_credits_usd,
    ab.daily_debits_native * p.price_usd as daily_debits_usd,
    ab.daily_net_flow_native * p.price_usd as daily_net_flow_usd,
    p.price_usd as price_usd,
    coalesce(p.token_symbol, pc_token.token_symbol) as token_symbol,

    -- TOKEN IDENTITY (what token is this?)
    pc_token.protocol_code,
    pc_token.contract_type as token_contract_type,
    pc_token.contract_subtype as token_contract_subtype,
    pc_token.asset_class as token_asset_class,
    pc_token.peg_currency as token_peg_currency,

    -- ADDRESS DIM FLAG (is this address a reserve for this specific token?)
    -- Phase 3: derives from the Option B two-filter EXISTS anti-join against
    -- `gold_protocol_contracts_token_relationships` (see
    -- documentation/metrics/protocol_contracts_unified_design.md §4.B / §7.3).
    -- TVM legacy IN-list (`treasury`, `bridge`, `premint`) preserved verbatim —
    -- relationship_type list mirrors the per-type mapping (treasury / premint
    -- → token_issuer_held, bridge → token_bridge_lock). TVM is case-PRESERVED
    -- in the fact + gold_protocol_contracts + crosswalk (vm_type gate at bronze).
    -- No flavoring (no TVM supply cube downstream); single column.
    EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc
            on pc.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc.contract_address = pctr.contract_address
            and pc.is_current = true
        where pctr.contract_artemis_chain_id = ab.artemis_chain_id
            and pctr.contract_address = ab.address
            and pctr.linked_artemis_chain_id = ab.artemis_chain_id
            and pctr.linked_token_address = ab.contract_address
            and pc.contract_type in ('treasury', 'bridge', 'premint')
            and pctr.relationship_type in ('token_issuer_held', 'token_bridge_lock')
            and (pctr.active_to is null or pctr.active_to > ab.block_date)
            and pctr.active_from <= ab.block_date
    ) as is_reserve_for_this_token

from {{ ref("fact_tvm_address_balances") }} ab
left join {{ ref("vw_coingecko_daily_token_observations_by_chain") }} p
    on ab.block_date = p.price_date
    and ab.chain = p.chain
    and lower(ab.contract_address) = p.contract_address
left join {{ ref("gold_protocol_contracts") }} pc_token
    on ab.contract_address = pc_token.contract_address
    and ab.artemis_chain_id = pc_token.artemis_chain_id
    and pc_token.is_current = true
