{{ config(materialized="table", snowflake_warehouse="KAMINO") }}
with
    max_extraction_date as (
        select max(extraction_date) as max_extraction_date
        from {{ source("PROD_LANDING", "raw_kamino_usdc_main_market_metrics") }}
    )
select 
    value:accumulatedProtocolFees::float as accumulated_protocol_fees,
    value:assetPriceUSD::float as asset_price_usd,
    value:borrowInterestAPY::float as borrow_interest_apy,
    value:borrowTvl::float as borrow_tvl,
    value:depositTvl::float as deposit_tvl,
    value:exchangeRate::float as exchange_rate,
    value:mintAddress::string as mint_address,
    value:mintTotalSupply::float as mint_total_supply,
    value:protocolTakeRate::float as protocol_take_rate,
    value:supplyInterestAPY::float as supply_interest_apy,
    value:symbol::string as symbol,
    value:timestamp::date as timestamp,
    value:totalBorrows::float as total_borrows,
    value:totalLiquidity::float as total_liquidity,
    value:totalSupply::float as total_supply
from {{ source("PROD_LANDING", "raw_kamino_usdc_main_market_metrics") }},
lateral flatten(input => parse_json(source_json))
where extraction_date = (select max_extraction_date from max_extraction_date)