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
    from {{ source("PROD_LANDING", "raw_saros_dlmm_stats") }}
    qualify row_number() over (order by extraction_date desc) = 1
)
, pairs as (
    select
        date(ld.extraction_date) as date
        , ld.source_url

        , pair.value:"pair"::string as pair_address
        , pair.value:"activeBin"::number as active_bin
        , pair.value:"binStep"::number as bin_step
        , pair.value:"baseFactor"::number as base_factor

        , pair.value:"reserveX"::number as reserve_x_raw
        , pair.value:"reserveY"::number as reserve_y_raw

        , pair.value:"tokenX":"mintAddress"::string as tokenX_mint
        , pair.value:"tokenX":"symbol"::string as tokenX_symbol
        , pair.value:"tokenX":"decimals"::int as tokenX_decimals

        , pair.value:"tokenY":"mintAddress"::string as tokenY_mint
        , pair.value:"tokenY":"symbol"::string as tokenY_symbol
        , pair.value:"tokenY":"decimals"::int as tokenY_decimals

        , pair.value:"fees24h"::number as fees_24h_usd
        , pair.value:"feesApr"::float as fees_apr_pct
        , pair.value:"volume24h"::number as volume_24h_usd
        , pair.value:"totalLiquidity"::number as total_liquidity_usd

    from latest_data ld
        , lateral flatten(input => ld.root) root
        , lateral flatten(input => root.value:"pairs") pair
)
select
    *
from pairs
order by date desc