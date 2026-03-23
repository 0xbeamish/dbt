{{ config(
    alias="vw_token_transfers_enriched",
    materialized="view",
    enabled=true,
    database="GOLD",
    schema="EVM",
    group="evm_core"
) }}

-- Enriched token transfers view — event classification + protocol contract classification
--
-- Joins fact_evm_token_transfers to:
--   1. gold_events_metadata (via artemis_event_id) → event_name, event_type, event_category
--   2. gold_protocol_contracts on contract_address → token identity (USDC, stablecoin, etc.)
--   3. gold_protocol_contracts on from_address → reserve detection (treasury/bridge sender)
--   4. gold_protocol_contracts on to_address → reserve detection (treasury/bridge receiver)
--
-- The from/to protocol_contracts joins detect deployed contract addresses acting as
-- treasuries or bridges for the token being transferred. This is NOT entity/wallet
-- classification (Coinbase, geography, bots) — that comes from dim_address_labels
-- in the labeled view.
--
-- Derives: transfer_classification, supply impact flags
-- All classifications are always fresh — no materialization staleness.

select
    -- BASE TABLE COLUMNS (pass through)
    tt.chain,
    tt.artemis_chain_id,
    tt.vm_type,
    tt.block_date,
    tt.block_timestamp,
    tt.block_number,
    tt.transaction_hash,
    tt.transaction_index,
    tt.event_index,
    tt.contract_address,
    tt.topic_0,
    tt.artemis_event_id,
    tt.from_address,
    tt.to_address,
    tt.amount_raw,
    tt.transfer_category,
    tt.amount_native,
    tt.amount_usd,
    tt.price_usd,
    tt.token_symbol,
    tt.source_system,
    tt.ingested_at,
    tt.source_row_hash,

    -- EVENT CLASSIFICATION (from dim, always fresh)
    ed.event_name,
    ed.event_type,
    ed.event_category,

    -- TOKEN IDENTITY (from protocol_contracts on contract_address)
    pc_token.protocol_code,
    pc_token.contract_type as token_contract_type,
    pc_token.contract_subtype as token_contract_subtype,
    pc_token.asset_class as token_asset_class,

    -- FROM ADDRESS CLASSIFICATION (protocol_contracts on from_address)
    pc_from.contract_type as from_address_type,
    pc_from.contract_subtype as from_address_subtype,
    (
        pc_from.contract_address is not null
        and pc_from.parent_contract_address = tt.contract_address
        and pc_from.contract_type in ('treasury', 'bridge')
    ) as is_from_reserve_address,

    -- TO ADDRESS CLASSIFICATION (protocol_contracts on to_address)
    pc_to.contract_type as to_address_type,
    pc_to.contract_subtype as to_address_subtype,
    (
        pc_to.contract_address is not null
        and pc_to.parent_contract_address = tt.contract_address
        and pc_to.contract_type in ('treasury', 'bridge')
    ) as is_to_reserve_address,

    -- TRANSFER CLASSIFICATION (derived from protocol_contracts + transfer_category)
    case
        when tt.transfer_category = 'mint' then 'mint'
        when pc_from.contract_address is not null
             and pc_from.parent_contract_address = tt.contract_address
             and pc_from.contract_type = 'treasury' then 'reserve_release'
        when pc_from.contract_address is not null
             and pc_from.parent_contract_address = tt.contract_address
             and pc_from.contract_type = 'bridge' then 'bridge_inflow'
        when tt.transfer_category = 'burn' then 'burn'
        when pc_to.contract_address is not null
             and pc_to.parent_contract_address = tt.contract_address
             and pc_to.contract_type = 'treasury' then 'reserve_deposit'
        when pc_to.contract_address is not null
             and pc_to.parent_contract_address = tt.contract_address
             and pc_to.contract_type = 'bridge' then 'bridge_outflow'
        else 'transfer'
    end as transfer_classification,

    -- SUPPLY IMPACT FLAGS
    tt.transfer_category = 'mint' as is_supply_increase_mint,
    (
        pc_from.contract_address is not null
        and pc_from.parent_contract_address = tt.contract_address
        and pc_from.contract_type in ('treasury', 'bridge')
    ) as is_supply_increase_release,
    tt.transfer_category = 'burn' as is_supply_decrease_burn,
    (
        pc_to.contract_address is not null
        and pc_to.parent_contract_address = tt.contract_address
        and pc_to.contract_type in ('treasury', 'bridge')
    ) as is_supply_decrease_deposit

from {{ ref("fact_evm_token_transfers") }} tt
left join {{ ref("gold_events_metadata") }} ed
    on tt.artemis_event_id = ed.artemis_event_id
    and ed.is_current = true
left join {{ ref("gold_protocol_contracts") }} pc_token
    on tt.contract_address = pc_token.contract_address
    and tt.artemis_chain_id = pc_token.artemis_chain_id
    and pc_token.is_current = true
left join {{ ref("gold_protocol_contracts") }} pc_from
    on tt.from_address = pc_from.contract_address
    and tt.artemis_chain_id = pc_from.artemis_chain_id
    and pc_from.is_current = true
left join {{ ref("gold_protocol_contracts") }} pc_to
    on tt.to_address = pc_to.contract_address
    and tt.artemis_chain_id = pc_to.artemis_chain_id
    and pc_to.is_current = true
