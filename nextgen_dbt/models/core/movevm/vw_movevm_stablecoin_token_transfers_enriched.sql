{{ config(
    alias="vw_stablecoin_token_transfers_enriched",
    materialized="view",
    database="GOLD",
    schema="MOVEVM",
    snowflake_warehouse='NEXTGEN_MOVEVM_LARGE',
    group="movevm_core"
) }}

{# GOLD.MOVEVM: Enriched stablecoin token transfers view.

   Joins fact_movevm_stablecoin_token_transfers to:
     1. gold_protocol_contracts -> symbol, decimals, asset_class, protocol_code
     2. vw_coingecko_daily_token_observations_by_chain -> price_usd (#4387; was daily_token_prices_by_chain pre-#4387)
     3. gold_protocol_contracts (pc_from / pc_to) -> reserve detection on both legs

   AMOUNT SHAPE:
     fact_movevm_token_transfers carries BOTH `amount` (decimals-adjusted at
     Bronze via DIM_TOKENS.DECIMALS) and `amount_raw` (NUMBER, pre-division).
     Use `amount` directly as `amount_native` to match EVM/SVM semantic
     (human-readable units); `amount_raw` is preserved on the fact view for
     consumers that need integer precision.

   SYMBOL FALLBACK:
     2-tier coalesce: price-feed symbol → protocol_contracts token_symbol.
     EVM uses a 3-tier coalesce (#4093) with a token-side pc_token join, but
     MoveVM/Aptos coverage in vw_coingecko_daily_token_observations_by_chain is uncertain at this
     stage of onboarding — we default to the safe 2-tier fallback that the
     SVM enriched view uses. Bump to 3-tier if symbol-NULL gaps appear after
     prod backfill.

   ADDRESS CASE:
     MoveVM addresses are 0x-prefixed 64-hex (canonical hex is lowercase, so
     lower() is a no-op on canonicalized form). gold_protocol_contracts and
     vw_coingecko_daily_token_observations_by_chain both lowercase at the source; we apply
     lower() at the join boundary defensively to match.

   NAMING NOTE vs vw_evm_token_transfers_enriched:
     MoveVM has `transfer_category` directly ({'mint','burn','transfer'}),
     mirroring SVM. NO topic_0 / artemis_event_id / event_name / event_type /
     event_category — MoveVM token_transfers do not flow through an event-ABI
     decoding pipeline, so the enriched view skips the event_metadata join
     (simpler than EVM, identical to SVM). #}

select
    tt.block_timestamp,
    tt.block_date,
    tt.block_number,
    tt.transaction_hash,
    tt.event_index,
    tt.from_address,
    tt.to_address,
    tt.amount,
    tt.amount_raw,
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

    -- Bronze decimals-adjusts via DIM_TOKENS.DECIMALS, so `amount` IS the
    -- human-readable value. Emit amount_native as a passthrough to match EVM/SVM
    -- enriched view shape (amount_raw → amount_native → amount_usd).
    tt.amount as amount_native,
    tt.amount * p.price_usd as amount_usd,
    p.price_usd as price_usd,
    coalesce(p.token_symbol, pc.token_symbol) as token_symbol,

    -- Reserve detection (from protocol_contracts dim on from/to addresses)
    pc_from.contract_type as from_address_type,
    pc_from.contract_subtype as from_address_subtype,
    pc_to.contract_type as to_address_type,
    pc_to.contract_subtype as to_address_subtype,
    (pc_from.contract_type in ('treasury', 'premint')) as is_from_reserve_address,
    (pc_to.contract_type in ('treasury', 'premint')) as is_to_reserve_address,

    -- Transfer classification (matches EVM/SVM vw_*_token_transfers_enriched pattern)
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

from {{ ref("fact_movevm_stablecoin_token_transfers") }} tt
left join {{ ref("gold_protocol_contracts") }} pc
    on lower(tt.contract_address) = pc.contract_address
    and tt.artemis_chain_id = pc.artemis_chain_id
    and pc.is_current = true
left join {{ ref("vw_coingecko_daily_token_observations_by_chain") }} p
    on tt.block_date = p.price_date
    and tt.chain = p.chain
    and lower(tt.contract_address) = p.contract_address
left join {{ ref('gold_protocol_contracts') }} pc_from
    on lower(tt.from_address) = pc_from.contract_address
    and tt.artemis_chain_id = pc_from.artemis_chain_id
    and pc_from.is_current = true
left join {{ ref('gold_protocol_contracts') }} pc_to
    on lower(tt.to_address) = pc_to.contract_address
    and tt.artemis_chain_id = pc_to.artemis_chain_id
    and pc_to.is_current = true
