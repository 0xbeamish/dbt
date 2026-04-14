{{ config(
    alias="vw_token_transfers_enriched",
    materialized="view",
    database="CORE",
    schema="SVM",
    group="svm_core"
) }}

-- CORE.SVM: Enriched token transfers view
--
-- Joins fact_svm_token_transfers to:
--   1. dim_svm_stablecoin_contracts -> symbol, decimals, coingecko_id
--   2. daily_token_prices_by_chain -> price_usd (join on chain + contract_address + date)
--
-- Computes: amount_native (amount / 10^decimals), amount_usd (amount_native * price)
-- Adds: token_asset_class = 'stablecoin' when matched to stablecoin contracts dim
--
-- For SVM, the raw `amount` from Flipside is already in the smallest unit.
-- The stablecoin contracts dim provides decimals for scaling.
--
-- Pricing join uses daily_token_prices_by_chain which is keyed on
-- (date, chain, contract_address) -- same pattern as EVM enrichment.

select
    tt.block_timestamp,
    tt.block_date,
    tt.block_number,
    tt.tx_hash,
    tt.transfer_index,
    tt.from_address,
    tt.to_address,
    tt.amount as amount_raw,
    tt.contract_address,
    tt.transfer_type,
    tt.artemis_chain_id,
    tt.chain,
    tt.vm_type,
    tt.source_system,
    tt.ingested_at,

    -- DECIMALS + AMOUNT SCALING
    sc.symbol,
    sc.decimals,
    sc.coingecko_id,
    tt.amount / pow(10, sc.decimals)::number(38,0) as amount_native,
    amount_native * p.price as amount_usd,
    p.price as price_usd,

    -- TOKEN IDENTITY
    case when sc.mint_address is not null then 'stablecoin' end as token_asset_class

from {{ ref("fact_svm_token_transfers") }} tt
left join {{ ref("dim_svm_stablecoin_contracts") }} sc
    on tt.contract_address = sc.mint_address
    and sc.is_current = true
left join {{ ref("daily_token_prices_by_chain") }} p
    on tt.block_date = p.date
    and tt.chain = p.chain
    and tt.contract_address = p.contract_address
