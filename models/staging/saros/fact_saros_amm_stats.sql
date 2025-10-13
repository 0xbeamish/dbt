{{ 
    config(
        materialized="table"
        , snowflake_warehouse="SAROS"
    ) 
}}

with latest_data as (
    select
        extraction_date
        , source_url
        , parse_json(source_json) as root
    from {{ source("PROD_LANDING", "raw_saros_amm_stats") }}
    qualify row_number() over (order by extraction_date desc) = 1
)
, pairs as (
    select
        date(ld.extraction_date) as date
        , ld.source_url

        , pool.value:"poolAddress"::string as pool_address

        , pool.value:"token0":"mintAddress"::string as token0_mint
        , pool.value:"token0":"symbol"::string as token0_symbol
        , pool.value:"token0":"decimals"::string as token0_decimals
        , pool.value:"token0":"name"::string as token0_name
        , pool.value:"token0":"image"::string as token0_image

        , pool.value:"token1":"mintAddress"::string as token1_mint
        , pool.value:"token1":"symbol"::string as token1_symbol
        , pool.value:"token1":"decimals"::string as token1_decimals
        , pool.value:"token1":"name"::string as token1_name
        , pool.value:"token1":"image"::string as token1_image

        , pool.value:"liquidity"::float as tvl_usd
        , pool.value:"volume24h"::float as vol24h_usd
        , pool.value:"fee24h"::float as fee24h_usd
        , pool.value:"apr24h"::float as apr24h_pct

    from latest_data ld,
         lateral flatten(input => ld.root) pool
)
select
    *
from pairs
order by date desc