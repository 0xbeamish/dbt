{{ config(
    materialized="incremental",
    unique_key=["date_day", "asset_id"],
    snowflake_warehouse="STANDARD_8D737A18"
) }}

select
    date as date_day
    , agg.chain as chain_name
    , ca.chain_agnostic_id as chain_id
    , case
        when substr(ca.chain_agnostic_id, 0, 7) = 'eip155:' then lower(ca.chain_agnostic_id || ':' || replace(replace(contract_address, '0x', ''), '0:', ''))
        when substr(ca.chain_agnostic_id, 0, 11) = 'sui:mainnet' then ca.chain_agnostic_id || ':' || SPLIT_PART(replace(contract_address, '0x', ''), '::', 1)
        else ca.chain_agnostic_id || ':' || replace(replace(contract_address, '0x', ''), '0:', '')
    end as asset_id
    , contract_address
    , case
        when symbol = 'USDFALCON' then 'USDF'
        when symbol = 'S_USD' then 'SUSD'
        else symbol
    end as asset_symbol
    , sum(stablecoin_supply) as supply_usd
from {{ ref("agg_daily_stablecoin_breakdown_with_labels_silver") }} agg
left join {{ ref("chain_agnostic_ids") }} ca
    on agg.chain = ca.chain
-- where symbol in ('USDT', 'USDC', 'USDe', 'USDS', 'DAI', 'USDtb', 'FDUSD', 'PYUSD', 'USD0', 'TUSD', 'RLUSD', 'BUSD', 'EURC', 'cUSD')-- TODO: Need to keep a list of assets to include not remove
{% if is_incremental() %}
    {# 7-day lookback: matches the Iceberg sync window (DELETE+INSERT last 7 days)
       so silver, gold, and Iceberg all reprocess the same date range. #}
    where date >= (select DATEADD('day', -7, max(date_day)) from {{ this }})
{% endif %}
group by date_day, chain_name, chain_id, asset_id, contract_address, asset_symbol
