{{ config(
    alias="vw_token_transfers_enriched",
    materialized="view",
    database="GOLD",
    schema="TVM",
    snowflake_warehouse='NEXTGEN_TON_LARGE',
    group="tvm_core"
) }}

{# GOLD.TVM: Enriched TVM token transfers view — universal, all tokens.

   Joins fact_tvm_token_transfers to:
     1. gold_protocol_contracts on contract_address → token identity
        (symbol, asset_class, protocol_code). LEFT JOIN — non-stablecoin
        rows pass through with NULL token_asset_class.
     2. vw_coingecko_daily_token_observations_by_chain
        (nextgen_dbt/models/dimensions/coingecko/token_prices/gold/) →
        price_usd / token_symbol per (price_date, chain, contract).
     3. gold_protocol_contracts (pc_from / pc_to) → reserve detection
        on from_address / to_address.

   STABLECOIN FILTERING: not applied here. Consumers filter at query
   time via `WHERE token_asset_class = 'stablecoin'` (mirrors EVM
   pattern). Replaces the previous fact_tvm_stablecoin_token_transfers
   layer with consumer-side filtering — single canonical view for all
   token classes.

   ADDRESS CASE: TVM addresses on the fact table are case-preserving
   (UPPERCASE hex `0:HEX...`). gold_protocol_contracts is lowercased
   at Bronze. All protocol_contracts joins use lower(tt.<col>) at the
   boundary; the fact-side columns are preserved unchanged.

   AMOUNT MODEL: TVM bronze pre-decimal-adjusts amounts via
   amount_raw / pow(10, decimals) into NUMBER(38,18). So `amount` IS
   the human-readable native value. We emit amount_native as a
   passthrough alias for column-shape parity with the EVM enriched
   view (amount_raw → amount_native → amount_usd).

   transfer_category is carried directly through from the fact
   (TON-index pre-decodes TEP-74 events into {'transfer','mint','burn'};
   no decoder pass needed downstream). #}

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

    -- TVM bronze pre-decimal-adjusts amounts; `amount` IS the human-readable
    -- value. amount_native is a passthrough alias for EVM-cube column-shape
    -- parity (amount_raw → amount_native → amount_usd).
    tt.amount as amount_native,
    tt.amount * p.price_usd as amount_usd,
    p.price_usd as price_usd,
    coalesce(p.token_symbol, pc.token_symbol) as token_symbol,

    -- Reserve detection — Phase 3 anti-join derivation against
    -- `gold_protocol_contracts_token_relationships` (Option B two-filter,
    -- TVM-scoped IN-lists). See design doc §4.B / §7.3.
    -- Mirrors fact_evm_token_transfers_enriched: address must be a reserve
    -- FOR THE SPECIFIC TOKEN being transferred (`pctr.linked_token_address`
    -- match) — without this guard, a treasury for token A would be flagged as
    -- a reserve when transferring token B. Contract types include 'bridge'
    -- (EVM parity) and 'premint' (TVM-specific reserve concept from the
    -- original PR — TON jetton master premints). TVM is case-PRESERVED
    -- across fact + dim + crosswalk (vm_type gate at bronze).
    pc_from.contract_type as from_address_type,
    pc_from.contract_subtype as from_address_subtype,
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
            and pctr.contract_address = tt.from_address
            and pctr.linked_artemis_chain_id = tt.artemis_chain_id
            and pctr.linked_token_address = tt.contract_address
            and pc.contract_type in ('treasury', 'bridge', 'premint')
            and pctr.relationship_type in ('token_issuer_held', 'token_bridge_lock')
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_from_reserve_address,
    EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc
            on pc.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc.contract_address = pctr.contract_address
            and pc.is_current = true
        where pctr.contract_artemis_chain_id = tt.artemis_chain_id
            and pctr.contract_address = tt.to_address
            and pctr.linked_artemis_chain_id = tt.artemis_chain_id
            and pctr.linked_token_address = tt.contract_address
            and pc.contract_type in ('treasury', 'bridge', 'premint')
            and pctr.relationship_type in ('token_issuer_held', 'token_bridge_lock')
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_to_reserve_address,

    -- Transfer classification (mirrors fact_evm_token_transfers_enriched 7-way
    -- split + adds 'premint' for the TON premint case). bridge_inflow /
    -- bridge_outflow only fire once gold_protocol_contracts gains 'bridge'
    -- contract_type rows for TVM jettons (forward-compat).
    case
        when tt.transfer_category = 'mint' then 'mint'
        when pc_from.contract_address is not null
             and pc_from.parent_contract_address = tt.contract_address
             and pc_from.contract_type in ('treasury', 'premint')
             then 'reserve_release'
        when pc_from.contract_address is not null
             and pc_from.parent_contract_address = tt.contract_address
             and pc_from.contract_type = 'bridge'
             then 'bridge_inflow'
        when tt.transfer_category = 'burn' then 'burn'
        when pc_to.contract_address is not null
             and pc_to.parent_contract_address = tt.contract_address
             and pc_to.contract_type in ('treasury', 'premint')
             then 'reserve_deposit'
        when pc_to.contract_address is not null
             and pc_to.parent_contract_address = tt.contract_address
             and pc_to.contract_type = 'bridge'
             then 'bridge_outflow'
        else 'transfer'
    end as transfer_classification,

    -- Supply impact flags — Phase 3 anti-join derivation (logical inverse of
    -- is_from_reserve_address / is_to_reserve_address).
    tt.transfer_category = 'mint' as is_supply_increase_mint,
    EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc
            on pc.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc.contract_address = pctr.contract_address
            and pc.is_current = true
        where pctr.contract_artemis_chain_id = tt.artemis_chain_id
            and pctr.contract_address = tt.from_address
            and pctr.linked_artemis_chain_id = tt.artemis_chain_id
            and pctr.linked_token_address = tt.contract_address
            and pc.contract_type in ('treasury', 'bridge', 'premint')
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
            and pctr.contract_address = tt.to_address
            and pctr.linked_artemis_chain_id = tt.artemis_chain_id
            and pctr.linked_token_address = tt.contract_address
            and pc.contract_type in ('treasury', 'bridge', 'premint')
            and pctr.relationship_type in ('token_issuer_held', 'token_bridge_lock')
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_supply_decrease_deposit

from {{ ref("fact_tvm_token_transfers") }} tt
-- TVM is case-PRESERVED across both fact tables and gold_protocol_contracts
-- (per the bronze_protocol_contracts vm_type gate). Wrapping tt.<addr> in lower()
-- corrupts these joins — pc.contract_address is uppercase hex for TVM rows.
-- Prices are stored lowercase upstream, so the prices join keeps lower() for now.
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
