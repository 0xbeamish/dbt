{{ config(
    alias="vw_address_balances_enriched",
    materialized="view",
    database="CORE",
    schema="SVM",
    group="svm_core"
) }}

-- CORE.SVM: Enriched address balances view
--
-- Joins fact_svm_address_balances to:
--   1. dim_svm_stablecoin_contracts -> symbol, decimals, coingecko_id
--   2. daily_token_prices_by_chain -> price_usd (join on chain + contract_address + date)
--
-- Computes: balance_native (balance_raw / 10^decimals), balance_usd (balance_native * price)
-- Adds: token_asset_class = 'stablecoin' when matched to stablecoin contracts dim

select
    ab.block_date,
    ab.address,
    ab.contract_address,
    ab.balance_raw,
    ab.owner_address,
    ab.artemis_chain_id,
    ab.chain,
    ab.vm_type,
    ab.source_system,
    ab.ingested_at,

    -- DECIMALS + BALANCE SCALING
    sc.symbol,
    sc.decimals,
    sc.coingecko_id,
    ab.balance_raw / pow(10, sc.decimals)::number(38,0) as balance_native,
    balance_native * p.price as balance_usd,
    p.price as price_usd,

    -- TOKEN IDENTITY
    case when sc.mint_address is not null then 'stablecoin' end as token_asset_class

from {{ ref("fact_svm_address_balances") }} ab
left join {{ ref("dim_svm_stablecoin_contracts") }} sc
    on ab.contract_address = sc.mint_address
    and sc.is_current = true
left join {{ ref("daily_token_prices_by_chain") }} p
    on ab.block_date = p.date
    and ab.chain = p.chain
    and ab.contract_address = p.contract_address
