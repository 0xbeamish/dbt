{{ config(
    alias='vw_token_transfers_enriched',
    materialized='view',
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    group='stellar_core'
) }}

{# GOLD.STELLAR: Enriched general token transfers view.

   Mirrors vw_evm_token_transfers_enriched: joins decimals + pricing + token
   identity + reserve detection over fact_stellar_token_transfers (general,
   not stablecoin-scoped).

   Joins:
     1. gold_protocol_contracts (pc_token) on contract_address → token
        identity (symbol, decimals, asset_class, protocol_code, peg).
        LEFT JOIN — non-stablecoin tokens get NULL token_asset_class etc.
     2. vw_coingecko_daily_token_observations_by_chain (p) on
        (block_date, chain, contract_address) → price_usd, token_symbol.
        2-tier symbol coalesce: pricing-view symbol → pc.token_symbol.
     3. gold_protocol_contracts (pc_from / pc_to) on from/to address →
        reserve detection (treasury / bridge / premint).

   ADDRESS CASE: Stellar Base32 case-sensitive. Direct equality on all
   join boundaries — NO lower(). Per SEP-23 + feedback_case_sensitive_chain_addresses.md.

   AMOUNT shape: Stellar `amount` is decimal-adjusted at source (SDF
   pre-applies). Aliased to amount_native for parity with EVM/SVM
   enriched-view column shape. amount_usd = amount * price_usd.

   SUPPLY-IMPACT FLAGS: computed for every row but only meaningful for
   stablecoin tokens (where treasury/bridge dim entries exist in
   gold_protocol_contracts). For non-stablecoin tokens, pc_from / pc_to
   joins find no row → flags are FALSE → cube emits zero supply volume
   for non-stablecoin (correct).

   For Stellar specifically, transfer_type from the SDF mart drives
   mint/burn classification (Stellar classic uses Payment ops from/to
   issuer; SAC uses explicit mint/burn event types). Stellar `clawback`
   (issuer-initiated supply destruction) is bucketed into is_supply_decrease_burn. #}

select
    -- Pass-through from fact
    tt.block_timestamp,
    tt.block_date,
    tt.block_number,
    tt.transaction_hash,
    tt.transaction_id,
    tt.transfer_index,
    tt.transfer_type,
    tt.from_address,
    tt.to_address,
    tt.to_muxed,
    tt.from_address_type,
    tt.to_address_type,
    tt.contract_address,
    tt.asset_code,
    tt.asset_issuer,
    tt.asset_type,
    tt.contract_id,
    tt.amount,
    tt.source_value,
    tt.event_topic,
    tt.event_type,
    tt.is_soroban,
    tt.unique_key,
    tt.artemis_chain_id,
    tt.chain,
    tt.vm_type,
    tt.source_system,
    tt.source_unique_id,
    tt.source_row_hash,
    tt.ingested_at,
    tt.updated_at,

    -- Decimals + token identity (NULL for non-stablecoin tokens with no dim entry)
    pc_token.decimals,
    pc_token.protocol_code,
    pc_token.contract_type as token_contract_type,
    pc_token.contract_subtype as token_contract_subtype,
    pc_token.asset_class as token_asset_class,
    pc_token.peg_currency as token_peg_currency,

    -- amount_native = amount (already decimal-adjusted at source); amount_usd via pricing view
    tt.amount as amount_native,
    (tt.amount * p.price_usd)::float as amount_usd,
    p.price_usd as price_usd,
    coalesce(p.token_symbol, tt.symbol, pc_token.token_symbol) as token_symbol,

    -- Reserve detection on from/to addresses
    pc_from.contract_type as from_address_protocol_type,
    pc_from.contract_subtype as from_address_protocol_subtype,
    pc_to.contract_type as to_address_protocol_type,
    pc_to.contract_subtype as to_address_protocol_subtype,
    (pc_from.contract_type in ('treasury', 'premint', 'bridge')) as is_from_reserve_address,
    (pc_to.contract_type in ('treasury', 'premint', 'bridge')) as is_to_reserve_address,

    -- Transfer classification (mint / reserve_release / burn / reserve_deposit / transfer).
    -- Uses transfer_type from SDF: 'mint' / 'burn' / 'clawback' for explicit supply
    -- events (SAC + classic clawback); reserve_release/deposit from protocol_contracts
    -- treasury/bridge classification.
    case
        when tt.transfer_type = 'mint' then 'mint'
        when pc_from.contract_address is not null
             and pc_from.contract_type in ('treasury', 'premint')
             then 'reserve_release'
        when tt.transfer_type in ('burn', 'clawback') then 'burn'
        when pc_to.contract_address is not null
             and pc_to.contract_type in ('treasury', 'premint')
             then 'reserve_deposit'
        else 'transfer'
    end as transfer_classification,

    -- Supply-impact flags (Stellar clawback bucketed into is_supply_decrease_burn).
    tt.transfer_type = 'mint' as is_supply_increase_mint,
    (pc_from.contract_address is not null
     and pc_from.contract_type in ('treasury', 'premint')) as is_supply_increase_release,
    tt.transfer_type in ('burn', 'clawback') as is_supply_decrease_burn,
    (pc_to.contract_address is not null
     and pc_to.contract_type in ('treasury', 'premint')) as is_supply_decrease_deposit

from {{ ref('fact_stellar_token_transfers') }} tt
left join {{ ref('gold_protocol_contracts') }} pc_token
    on tt.contract_address = pc_token.contract_address
    and tt.artemis_chain_id = pc_token.artemis_chain_id
    and pc_token.is_current = true
left join {{ ref('vw_coingecko_daily_token_observations_by_chain') }} p
    on tt.block_date = p.price_date
    and tt.chain = p.chain
    and tt.contract_address = p.contract_address
left join {{ ref('gold_protocol_contracts') }} pc_from
    on tt.from_address = pc_from.contract_address
    and tt.artemis_chain_id = pc_from.artemis_chain_id
    and pc_from.is_current = true
left join {{ ref('gold_protocol_contracts') }} pc_to
    on tt.to_address = pc_to.contract_address
    and tt.artemis_chain_id = pc_to.artemis_chain_id
    and pc_to.is_current = true
