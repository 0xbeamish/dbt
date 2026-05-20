{{ config(
    alias="vw_token_transfers_enriched",
    materialized="view",
    database="GOLD",
    schema="EVM",
    group="evm_core",
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- Enriched token transfers view — decimals + pricing + event classification + protocol contracts
--
-- Joins fact_evm_token_transfers to:
--   1. gold_chains_metadata → enforced_token_decimals (chain-level override)
--   2. vw_coingecko_token_contracts_canonical → per-contract decimals, used for amount_native.
--      Canonical (chain, contract_address)-unique surface; same cg row that pricing routes
--      through, so amount_native and amount_usd derive from a consistent CG row.
--   3. vw_coingecko_daily_token_observations_by_chain → amount_usd, price_usd, token_symbol (#4200; was daily_token_prices_by_chain pre-#4200)
--   4. gold_events_metadata (via artemis_event_id) → event_type, event_category
--   5. gold_protocol_contracts on contract_address → token identity (USDC, stablecoin, etc.)
--   6. gold_protocol_contracts on from_address → reserve detection (treasury/bridge sender) + transfer_classification label
--   7. gold_protocol_contracts on to_address → reserve detection (treasury/bridge receiver) + transfer_classification label
--   8. gold_protocol_contracts_token_relationships — crosswalk-based per-pair anti-join
--      driving the Phase 3 circulation + supply-impact derivations
--      (see documentation/metrics/protocol_contracts_unified_design.md §4.B / §7.3).
--      `transfer_classification` continues using the legacy single-parent
--      `parent_contract_address` predicate; migration deferred to Phase 5.
--
-- The base table contains only on-chain extraction facts (amount_raw). All scaling
-- (amount_native), pricing (amount_usd), and dim enrichment are computed here so
-- that decimals fixes, pricing corrections, and dim reclassifications are reflected
-- instantly without rebuilding the base table.
--
-- The from/to protocol_contracts joins detect deployed contract addresses acting as
-- treasuries or bridges for the token being transferred. This is NOT entity/wallet
-- classification (Coinbase, geography, bots) — that comes from dim_address_labels
-- in the labeled view.
--
-- Derives: amount_native, amount_usd, price_usd, token_symbol, transfer_classification, supply impact flags
-- All enrichment is always fresh — no materialization staleness.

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
    tt.event_name,
    tt.from_address,
    tt.to_address,
    tt.amount_raw,
    tt.transfer_category,

    -- DECIMALS RESOLUTION — three-tier waterfall (see macros/evm/resolve_token_decimals.sql):
    --   1. c.enforced_token_decimals — chain-enforced standard (e.g. Tempo TIP-20 = 6).
    --      Non-NULL only for chains where the token standard pins the value.
    --   2. cm.decimals — CoinGecko canonical (vw_coingecko_token_contracts_canonical).
    --      Same (chain, contract_address)-unique row pricing routes through, so
    --      amount_native and amount_usd derive from a consistent CG row.
    --   3. pc_token.decimals — gold_protocol_contracts fallback for CG-absent tokens
    --      (ANGLE_USD, M, …). Fires only when cm.decimals is NULL, which also means
    --      p.price_usd is NULL — amount_usd remains NULL on this path. The tier-3
    --      fallback recovers amount_native without conjuring a price.
    tt.amount_raw / pow(10, {{ resolve_token_decimals() }})::number(38,0) as amount_native,
    amount_native * p.price_usd as amount_usd,
    p.price_usd as price_usd,
    -- token_symbol: coingecko primary (lowercased per upstream convention), fall back to
    -- gold_protocol_contracts when coingecko lags ingest (intra-day gap) or has no coverage
    -- (~50 minor stablecoins). LOWER() on the fallback matches the coingecko-side case so
    -- downstream consumers see a single lowercase symbol space.
    coalesce(p.token_symbol, lower(pc_token.token_symbol)) as token_symbol,
    tt.source_system,
    tt.ingested_at,
    tt.source_row_hash,

    -- EVENT CLASSIFICATION (from dim, always fresh)
    ed.event_type,
    ed.event_category,

    -- TOKEN IDENTITY (from protocol_contracts on contract_address)
    pc_token.protocol_code,
    pc_token.contract_type as token_contract_type,
    pc_token.contract_subtype as token_contract_subtype,
    pc_token.asset_class as token_asset_class,
    pc_token.peg_currency as token_peg_currency,

    -- FROM ADDRESS CLASSIFICATION (protocol_contracts on from_address)
    pc_from.contract_type as from_address_type,
    pc_from.contract_subtype as from_address_subtype,
    -- is_from_address_circulating — TRUE when from_address is NOT an
    -- exclusion-flavored reserve for tt.contract_address under `_scrubbed`.
    -- Phase 3: derives from the Option B two-filter NOT EXISTS anti-join
    -- against `gold_protocol_contracts_token_relationships` (see
    -- documentation/metrics/protocol_contracts_unified_design.md §4.B).
    -- Default TRUE for ordinary EOAs (no crosswalk row → NOT EXISTS = TRUE).
    -- Parity cube filters on this to mirror legacy mint/burn zeroing per
    -- macros/stablecoins/agg_chain_stablecoin_transfers.sql:379-425 + the
    -- supply-zeroing path in stablecoin_metrics_automatic_labels.sql:12-39.
    -- Transfer-grain cubes do NOT apply Fork F per design §5; this flag stays
    -- single-column (no `__scrubbed` / `__all` flavor split here).
    NOT EXISTS (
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
            and pc.contract_type in {{ scrubbed_exclusion_contract_types() }}
            and pctr.relationship_type in {{ scrubbed_exclusion_relationship_types() }}
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_from_address_circulating,

    -- TO ADDRESS CLASSIFICATION (protocol_contracts on to_address)
    pc_to.contract_type as to_address_type,
    pc_to.contract_subtype as to_address_subtype,
    -- is_to_address_circulating — symmetric to is_from_address_circulating
    -- on the to_address (Phase 3 anti-join derivation).
    NOT EXISTS (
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
            and pc.contract_type in {{ scrubbed_exclusion_contract_types() }}
            and pctr.relationship_type in {{ scrubbed_exclusion_relationship_types() }}
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_to_address_circulating,

    -- TRANSFER CLASSIFICATION (derived from protocol_contracts + transfer_category).
    -- Continues using the legacy single-parent `parent_contract_address` predicate
    -- for the 'reserve_release' / 'bridge_inflow' / 'reserve_deposit' /
    -- 'bridge_outflow' labels — this multi-valued classification migrates to the
    -- crosswalk in Phase 5 alongside `parent_contract_address` retirement. The
    -- boolean circulation + supply-impact flags above/below already use the
    -- Phase 3 anti-join.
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

    -- SUPPLY IMPACT FLAGS — Phase 3 anti-join derivation (logical inverse of
    -- is_from_address_circulating / is_to_address_circulating respectively).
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
            and pc.contract_type in {{ scrubbed_exclusion_contract_types() }}
            and pctr.relationship_type in {{ scrubbed_exclusion_relationship_types() }}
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
            and pc.contract_type in {{ scrubbed_exclusion_contract_types() }}
            and pctr.relationship_type in {{ scrubbed_exclusion_relationship_types() }}
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_supply_decrease_deposit

from {{ ref("fact_evm_token_transfers") }} tt
left join {{ ref("gold_chains_metadata") }} c
    on tt.artemis_chain_id = c.artemis_chain_id
    and c.is_current = true
left join {{ ref("vw_coingecko_token_contracts_canonical") }} cm
    on tt.chain = cm.chain
    and tt.contract_address = cm.contract_address
left join {{ ref("vw_coingecko_daily_token_observations_by_chain") }} p
    on tt.block_date = p.price_date
    and tt.chain = p.chain
    and tt.contract_address = p.contract_address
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
