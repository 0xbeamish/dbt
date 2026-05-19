{{ config(
    alias="vw_token_transfers_enriched",
    materialized="view",
    database="GOLD",
    schema="MOVEVM",
    snowflake_warehouse='NEXTGEN_MOVEVM_LARGE',
    group="movevm_core"
) }}

{# GOLD.MOVEVM: Generic enriched token transfers view — all tokens, mirrors vw_evm_token_transfers_enriched.

   Joins fact_movevm_token_transfers to:
     1. gold_protocol_contracts on contract_address -> token identity (USDC, stablecoin, etc.)
     2. vw_coingecko_daily_token_observations_by_chain -> price_usd, token_symbol (#4387; was daily_token_prices_by_chain pre-#4387)
     3. gold_protocol_contracts on from_address -> reserve detection (treasury/bridge sender)
     4. gold_protocol_contracts on to_address -> reserve detection (treasury/bridge receiver)

   Differences from vw_evm_token_transfers_enriched:
     - NO event_metadata join: MoveVM does not flow through an event-ABI decoding
       pipeline (no topic_0 / artemis_event_id / event_name / event_type /
       event_category). transfer_category comes directly from the leg-pair macro
       output ({'transfer','mint','burn'}).
     - 2-tier symbol coalesce (price feed → protocol_contracts) instead of EVM's
       3-tier (#4093). MoveVM CG coverage is uncertain at onboarding; bump to
       3-tier if symbol-NULL gaps appear after prod backfill.
     - lower() on join keys defensively (gold_protocol_contracts and
       vw_coingecko_daily_token_observations_by_chain both lowercase at source; MoveVM 0x-hex
       canonicalizes lowercase, so lower() is effectively a no-op here).
     - amount is already decimals-adjusted at Bronze via DIM_TOKENS.DECIMALS,
       so amount_native is a passthrough (matches the stablecoin enriched view's
       shape; differs from EVM where amount_native is computed in this view).

   Stablecoin consumers: filter `WHERE token_asset_class = 'stablecoin'` on this
   view, OR use vw_movevm_stablecoin_token_transfers_enriched (which reads from
   the pre-filtered fact_movevm_stablecoin_token_transfers). The stablecoin cube
   uses the latter today; future non-stablecoin consumers (DEX volume, native
   APT analytics) read from this generic view. #}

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

    -- TOKEN IDENTITY (from protocol_contracts on contract_address)
    pc_token.token_symbol as symbol,
    pc_token.decimals,
    pc_token.protocol_code,
    pc_token.contract_type as token_contract_type,
    pc_token.contract_subtype as token_contract_subtype,
    pc_token.asset_class as token_asset_class,
    pc_token.peg_currency as token_peg_currency,

    -- PRICING + amount conversions (amount is already decimals-adjusted at Bronze)
    tt.amount as amount_native,
    tt.amount * p.price_usd as amount_usd,
    p.price_usd as price_usd,
    coalesce(p.token_symbol, pc_token.token_symbol) as token_symbol,

    -- FROM ADDRESS CLASSIFICATION (protocol_contracts on from_address)
    -- Phase 3 anti-join derivation against
    -- `gold_protocol_contracts_token_relationships` (Option B two-filter,
    -- MoveVM-scoped IN-lists). See design doc §4.B / §7.3.
    pc_from.contract_type as from_address_type,
    pc_from.contract_subtype as from_address_subtype,
    EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc
            on pc.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc.contract_address = pctr.contract_address
            and pc.is_current = true
        where pctr.contract_artemis_chain_id = tt.artemis_chain_id
            and pctr.contract_address = lower(tt.from_address)
            and pctr.linked_artemis_chain_id = tt.artemis_chain_id
            and pctr.linked_token_address = lower(tt.contract_address)
            and pc.contract_type in ('treasury', 'bridge')
            and pctr.relationship_type in ('token_issuer_held', 'token_bridge_lock')
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_from_reserve_address,

    -- TO ADDRESS CLASSIFICATION (protocol_contracts on to_address)
    pc_to.contract_type as to_address_type,
    pc_to.contract_subtype as to_address_subtype,
    EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc
            on pc.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc.contract_address = pctr.contract_address
            and pc.is_current = true
        where pctr.contract_artemis_chain_id = tt.artemis_chain_id
            and pctr.contract_address = lower(tt.to_address)
            and pctr.linked_artemis_chain_id = tt.artemis_chain_id
            and pctr.linked_token_address = lower(tt.contract_address)
            and pc.contract_type in ('treasury', 'bridge')
            and pctr.relationship_type in ('token_issuer_held', 'token_bridge_lock')
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_to_reserve_address,

    -- TRANSFER CLASSIFICATION (mirrors EVM enriched view)
    case
        when tt.transfer_category = 'mint' then 'mint'
        when pc_from.contract_address is not null
             and pc_from.parent_contract_address = lower(tt.contract_address)
             and pc_from.contract_type = 'treasury' then 'reserve_release'
        when pc_from.contract_address is not null
             and pc_from.parent_contract_address = lower(tt.contract_address)
             and pc_from.contract_type = 'bridge' then 'bridge_inflow'
        when tt.transfer_category = 'burn' then 'burn'
        when pc_to.contract_address is not null
             and pc_to.parent_contract_address = lower(tt.contract_address)
             and pc_to.contract_type = 'treasury' then 'reserve_deposit'
        when pc_to.contract_address is not null
             and pc_to.parent_contract_address = lower(tt.contract_address)
             and pc_to.contract_type = 'bridge' then 'bridge_outflow'
        else 'transfer'
    end as transfer_classification,

    -- SUPPLY IMPACT FLAGS (mirrors EVM enriched view) — Phase 3 anti-join
    -- derivation (logical inverse of is_from_reserve_address / is_to_reserve_address).
    tt.transfer_category = 'mint' as is_supply_increase_mint,
    EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc
            on pc.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc.contract_address = pctr.contract_address
            and pc.is_current = true
        where pctr.contract_artemis_chain_id = tt.artemis_chain_id
            and pctr.contract_address = lower(tt.from_address)
            and pctr.linked_artemis_chain_id = tt.artemis_chain_id
            and pctr.linked_token_address = lower(tt.contract_address)
            and pc.contract_type in ('treasury', 'bridge')
            and pctr.relationship_type in ('token_issuer_held', 'token_bridge_lock')
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_supply_increase_release,
    tt.transfer_category = 'burn' as is_supply_decrease_burn,
    EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc
            on pc.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc.contract_address = pctr.contract_address
            and pc.is_current = true
        where pctr.contract_artemis_chain_id = tt.artemis_chain_id
            and pctr.contract_address = lower(tt.to_address)
            and pctr.linked_artemis_chain_id = tt.artemis_chain_id
            and pctr.linked_token_address = lower(tt.contract_address)
            and pc.contract_type in ('treasury', 'bridge')
            and pctr.relationship_type in ('token_issuer_held', 'token_bridge_lock')
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_supply_decrease_deposit

from {{ ref("fact_movevm_token_transfers") }} tt
left join {{ ref("gold_protocol_contracts") }} pc_token
    on lower(tt.contract_address) = pc_token.contract_address
    and tt.artemis_chain_id = pc_token.artemis_chain_id
    and pc_token.is_current = true
left join {{ ref("vw_coingecko_daily_token_observations_by_chain") }} p
    on tt.block_date = p.price_date
    and tt.chain = p.chain
    and lower(tt.contract_address) = p.contract_address
left join {{ ref("gold_protocol_contracts") }} pc_from
    on lower(tt.from_address) = pc_from.contract_address
    and tt.artemis_chain_id = pc_from.artemis_chain_id
    and pc_from.is_current = true
left join {{ ref("gold_protocol_contracts") }} pc_to
    on lower(tt.to_address) = pc_to.contract_address
    and tt.artemis_chain_id = pc_to.artemis_chain_id
    and pc_to.is_current = true
