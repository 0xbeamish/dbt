{{
    config(
        materialized="table",
        snowflake_warehouse="PUMPFUN",
        alias="fact_pumpfun_buybacks",
    )
}}

with max_extraction as (
    select max(extraction_date) as max_date
    from {{ source("PROD_LANDING", "raw_pumpfun_buybacks") }}
)
select
    -- Metadata columns
    extraction_date,
    source_url,
    
    -- Date from the JSON key
    f.key::date as date,
    
    -- Extract all metrics for each date from dailyBuybacks
    f.value:buybackSol::float as buyback_sol,
    f.value:buybackUsd::float as buyback_usd,
    f.value:lastUpdated::varchar as last_updated,
    f.value:pumpAmmFeesSol::float as pump_amm_fees_sol,
    f.value:pumpAmmFeesUsd::float as pump_amm_fees_usd,
    f.value:pumpAmmVolumeUsd::float as pump_amm_volume_usd,
    f.value:pumpFeesSol::float as pump_fees_sol,
    f.value:pumpFeesUsd::float as pump_fees_usd,
    f.value:pumpTokensBought::float as pump_tokens_bought,
    f.value:pumpVolumeUsd::float as pump_volume_usd,
    f.value:totalFeesSol::float as total_fees_sol,
    f.value:totalFeesUsd::float as total_fees_usd,
    f.value:totalVolumeUsd::float as total_volume_usd,
    f.value:transactionCount::int as transaction_count
    
from {{ source("PROD_LANDING", "raw_pumpfun_buybacks") }} base,
lateral flatten(input => parse_json(base.source_json):dailyBuybacks) f
where base.extraction_date = (select max_date from max_extraction)
order by date