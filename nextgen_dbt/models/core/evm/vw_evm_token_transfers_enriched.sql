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
--   6. gold_protocol_contracts on from_address → reserve detection (treasury/bridge sender)
--   7. gold_protocol_contracts on to_address → reserve detection (treasury/bridge receiver)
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

    -- DECIMALS RESOLUTION: chain-enforced standard takes precedence over CoinGecko.
    -- enforced_token_decimals is non-NULL only for chains where the token standard
    -- mandates a fixed value (e.g., Tempo TIP-20 = 6). For most chains it's NULL,
    -- falling through to per-contract decimals from the CANONICAL CoinGecko contract
    -- view — the same (chain, contract_address)-unique row that the pricing view
    -- (vw_coingecko_daily_token_observations_by_chain) joins through. This ensures
    -- amount_native uses decimals from the same cg_id as the price_usd in amount_usd.
    tt.amount_raw / pow(10, coalesce(c.enforced_token_decimals, cm.decimals))::number(38,0) as amount_native,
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
    -- is_from_address_circulating — TRUE when from_address is NOT a reserve-style
    -- address (treasury / bridge / peg_stability_mechanism / premint per Fork C5 umbrella). Default
    -- TRUE for user wallets (pc_from.contract_address IS NULL → NOT FALSE → TRUE).
    -- Parity cube filters on this to mirror legacy mint/burn zeroing per
    -- macros/stablecoins/agg_chain_stablecoin_transfers.sql:379-425 + the
    -- supply-zeroing path in stablecoin_metrics_automatic_labels.sql:12-39.
    -- See nextgen_dbt/documentation/metrics/rollout_playbook.md §F.
    NOT (
        pc_from.contract_address is not null
        and pc_from.parent_contract_address = tt.contract_address
        and pc_from.contract_type in ('treasury', 'bridge', 'peg_stability_mechanism', 'premint')
    ) as is_from_address_circulating,

    -- TO ADDRESS CLASSIFICATION (protocol_contracts on to_address)
    pc_to.contract_type as to_address_type,
    pc_to.contract_subtype as to_address_subtype,
    -- is_to_address_circulating — symmetric to is_from_address_circulating on the to_address.
    NOT (
        pc_to.contract_address is not null
        and pc_to.parent_contract_address = tt.contract_address
        and pc_to.contract_type in ('treasury', 'bridge', 'peg_stability_mechanism', 'premint')
    ) as is_to_address_circulating,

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
        and pc_from.contract_type in ('treasury', 'bridge', 'peg_stability_mechanism', 'premint')
    ) as is_supply_increase_release,
    tt.transfer_category = 'burn' as is_supply_decrease_burn,
    (
        pc_to.contract_address is not null
        and pc_to.parent_contract_address = tt.contract_address
        and pc_to.contract_type in ('treasury', 'bridge', 'peg_stability_mechanism', 'premint')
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
