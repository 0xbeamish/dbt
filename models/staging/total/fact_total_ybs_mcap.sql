{{
    config(
        materialized='table',
        snowflake_warehouse='TOTAL',
    )
}}

with base as (
    SELECT
        a.value:date::date as date
        , a.value:asset::string as asset
        , a.value:concatenated_name::string as concatenated_name
        , a.value:protocol::string as protocol
        , a.value:tvl_usd::number as total_ybs_supply
        , extraction_date
    FROM {{ source('PROD_LANDING', 'raw_yield_bearing_stablecoin_total_mc') }} ,
    LATERAL FLATTEN (input => parse_json(source_json)) a
    WHERE asset is not null
    QUALIFY ROW_NUMBER() OVER (PARTITION BY date, asset, concatenated_name, protocol ORDER BY extraction_date DESC) = 1
)
select
    date,
    sum(total_ybs_supply) as total_ybs_supply
from base
GROUP BY 1
