{{ config(
    alias="vw_stablecoin_token_transfers_enriched",
    materialized="view",
    database="GOLD",
    schema="SVM",
    group="svm_core",
    snowflake_warehouse='SOLANA'
) }}

{# GOLD.SVM: Enriched stablecoin token transfers view

   Joins fact_svm_stablecoin_token_transfers to:
     1. gold_protocol_contracts -> symbol, decimals, asset_class, protocol_code
     2. vw_coingecko_daily_token_observations_by_chain -> price_usd (#4200; was daily_token_prices_by_chain pre-#4200)

   gold_protocol_contracts.contract_address preserves original Base58 case for
   SVM (fixed in bronze_protocol_contracts.sql, closes #3873), so protocol_contracts
   joins use plain equality. The coingecko pricing join still uses lower() because
   the coingecko pipeline lowercases all addresses including SVM.

   NOTE: Unlike EVM (which stores raw integer amounts), Flipside Solana amounts
   are already decimal-adjusted (human-readable). There is no amount_raw /
   amount_native split — `amount` IS the native (human-readable) value.

   NAMING NOTE vs vw_evm_token_transfers_enriched:
     Aligned columns (Task 12): transaction_hash, event_index, transfer_category.
     Remaining accepted divergences:
       SVM column        EVM equivalent      Reason
       ----------        ---------------     ------
       amount            amount_raw           SVM is pre-decimal-adjusted; EVM is integer
       symbol            token_symbol         minor alias difference
     Missing from SVM entirely (no upstream support yet): topic_0, artemis_event_id,
     event_name, event_type, event_category, source_row_hash.
     Added in Task 10: from/to_address_type+subtype, is_from/to_reserve_address,
     transfer_classification, is_supply_* (via pc_from/pc_to joins). #}

select
    tt.block_timestamp,
    tt.block_date,
    tt.block_number,
    tt.transaction_hash,
    tt.event_index,
    tt.from_address,
    tt.to_address,
    tt.amount,
    tt.contract_address,
    tt.transfer_category,
    tt.artemis_chain_id,
    tt.chain,
    tt.vm_type,
    tt.source_system,
    tt.ingested_at,

    pc.token_symbol as symbol,
    pc.decimals,
    pc.protocol_code,
    pc.contract_type as token_contract_type,
    pc.contract_subtype as token_contract_subtype,
    pc.asset_class as token_asset_class,
    pc.peg_currency as token_peg_currency,

    -- Flipside pre-decimal-adjusts amounts, so `amount` IS the human-readable
    -- value. Emit amount_native as a passthrough to match the EVM enriched
    -- view column shape (amount_raw → amount_native → amount_usd).
    tt.amount as amount_native,
    tt.amount * p.price_usd as amount_usd,
    p.price_usd as price_usd,
    p.token_symbol,

    -- Reserve detection (from protocol_contracts dim on from/to addresses)
    pc_from.contract_type as from_address_type,
    pc_from.contract_subtype as from_address_subtype,
    pc_to.contract_type as to_address_type,
    pc_to.contract_subtype as to_address_subtype,
    (pc_from.contract_type in ('treasury', 'premint')) as is_from_reserve_address,
    (pc_to.contract_type in ('treasury', 'premint')) as is_to_reserve_address,

    -- Transfer classification (matches EVM vw_evm_token_transfers_enriched pattern)
    case
        when tt.transfer_category = 'mint' then 'mint'
        when pc_from.contract_address is not null
             and pc_from.contract_type in ('treasury', 'premint')
             then 'reserve_release'
        when tt.transfer_category = 'burn' then 'burn'
        when pc_to.contract_address is not null
             and pc_to.contract_type in ('treasury', 'premint')
             then 'reserve_deposit'
        else 'transfer'
    end as transfer_classification,

    -- Supply impact flags
    tt.transfer_category = 'mint' as is_supply_increase_mint,
    (pc_from.contract_address is not null
     and pc_from.contract_type in ('treasury', 'premint')) as is_supply_increase_release,
    tt.transfer_category = 'burn' as is_supply_decrease_burn,
    (pc_to.contract_address is not null
     and pc_to.contract_type in ('treasury', 'premint')) as is_supply_decrease_deposit

from {{ ref("fact_svm_stablecoin_token_transfers") }} tt
left join {{ ref("gold_protocol_contracts") }} pc
    on tt.contract_address = pc.contract_address
    and tt.artemis_chain_id = pc.artemis_chain_id
    and pc.is_current = true
left join {{ ref("vw_coingecko_daily_token_observations_by_chain") }} p
    on tt.block_date = p.price_date
    and tt.chain = p.chain
    and lower(tt.contract_address) = p.contract_address
left join {{ ref('gold_protocol_contracts') }} pc_from
    on tt.from_address = pc_from.contract_address
    and tt.artemis_chain_id = pc_from.artemis_chain_id
    and pc_from.is_current = true
left join {{ ref('gold_protocol_contracts') }} pc_to
    on tt.to_address = pc_to.contract_address
    and tt.artemis_chain_id = pc_to.artemis_chain_id
    and pc_to.is_current = true
