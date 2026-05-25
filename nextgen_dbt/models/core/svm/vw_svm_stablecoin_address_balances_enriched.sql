{{ config(
    alias="vw_stablecoin_address_balances_enriched",
    materialized="view",
    database="GOLD",
    schema="SVM",
    group="svm_core",
    snowflake_warehouse='SOLANA'
) }}

{# GOLD.SVM: Enriched stablecoin address balances view.

   Joins fact_svm_stablecoin_address_balances to:
     1. gold_protocol_contracts -> symbol, decimals, asset_class, protocol_code
     2. vw_coingecko_daily_token_observations_by_chain -> price_usd (#4200; was daily_token_prices_by_chain pre-#4200)

   gold_protocol_contracts.contract_address preserves original Base58 case for
   SVM (fixed in bronze_protocol_contracts.sql, closes #3873), so the
   protocol_contracts join uses plain equality. The coingecko pricing join
   still uses lower() because that pipeline lowercases all addresses including SVM.

   Column shape mirrors vw_evm_address_balances_enriched:
     - balance, balance_native, balance_usd
     - daily_credits_native/usd, daily_debits_native/usd, daily_net_flow_native/usd
     - transfer_count
     - token_asset_class, protocol_code, token_contract_type/subtype

   NOTE: Flipside Solana balances and flows are already decimal-adjusted
   (human-readable floats), so native columns pass through without a
   pow(10, decimals) divide. EVM's balance_raw is a raw integer; on EVM the
   enriched view does the decimal divide here. SVM doesn't need to.

   NAMING DRIFT vs vw_evm_address_balances_enriched — flagged for future alignment:
     SVM column   EVM equivalent
     ----------   ---------------
     symbol       token_symbol
#}

select
    ab.block_date,
    ab.address,
    ab.contract_address,
    ab.balance,
    ab.daily_credits_native,
    ab.daily_debits_native,
    ab.daily_net_flow_native,
    ab.transfer_count,
    ab.owner_address,
    ab.artemis_chain_id,
    ab.chain,
    ab.vm_type,
    ab.source_system,
    ab.ingested_at,

    pc.token_symbol as symbol,
    pc.decimals,
    pc.protocol_code,
    pc.contract_type as token_contract_type,
    pc.contract_subtype as token_contract_subtype,
    pc.asset_class as token_asset_class,

    -- Flipside pre-decimal-adjusts balances and flow amounts — native = passthrough.
    ab.balance as balance_native,
    ab.balance * p.price_usd as balance_usd,
    ab.daily_credits_native  * p.price_usd as daily_credits_usd,
    ab.daily_debits_native   * p.price_usd as daily_debits_usd,
    ab.daily_net_flow_native * p.price_usd as daily_net_flow_usd,
    p.price_usd as price_usd

from {{ ref("fact_svm_stablecoin_address_balances") }} ab
left join {{ ref("gold_protocol_contracts") }} pc
    on ab.contract_address = pc.contract_address
    and ab.artemis_chain_id = pc.artemis_chain_id
    and pc.is_current = true
left join {{ ref("vw_coingecko_daily_token_observations_by_chain") }} p
    on ab.block_date = p.price_date
    and ab.chain = p.chain
    and lower(ab.contract_address) = p.contract_address
