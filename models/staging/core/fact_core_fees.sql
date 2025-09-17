{{
    config(
        materialized="table",
        snowflake_warehouse="CORE",
    )
}}


with avg_gas_price as (
    SELECT
        LEFT(a.value:"statisticDate", 10)::date as date,
        a.value:"avgGasPrice"::number as avg_gas_price
    FROM
        {{ source("PROD_LANDING", "raw_core_avg_gas_price") }},
    LATERAL FLATTEN (input => parse_json(source_json):data) a
QUALIFY ROW_NUMBER() OVER (PARTITION BY LEFT(a.value:"statisticDate", 10)::date ORDER BY extraction_date DESC) = 1
)
,avg_gas_used as (
    SELECT
        LEFT(a.value:"statisticDate", 10)::date as date,
        a.value:"totalGasUsed"::number as avg_gas_used
    FROM
        {{ source("PROD_LANDING", "raw_core_avg_gas_used") }},
    LATERAL FLATTEN (input => parse_json(source_json):data) a
QUALIFY ROW_NUMBER() OVER (PARTITION BY LEFT(a.value:"statisticDate", 10)::date ORDER BY extraction_date DESC) = 1
)
select
    a.date
    , a.avg_gas_price
    , b.avg_gas_used
    , a.avg_gas_price * b.avg_gas_used as fees_raw
    -- Convert from gwei to native token (1e9 gwei = 1 token)
    , a.avg_gas_price * b.avg_gas_used / pow(10, 9) as fees_native
from avg_gas_price a
left join avg_gas_used b using (date)
