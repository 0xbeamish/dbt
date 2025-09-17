{{
    config(
        materialized="table",
        snowflake_warehouse="CORE",
    )
}}


SELECT
    LEFT(a.value:"statisticDate", 10)::date as date,
    a.value:"totalTransactions"::number as txns
FROM
    {{ source("PROD_LANDING", "raw_core_transactions") }},
    LATERAL FLATTEN (input => parse_json(source_json):data) a
QUALIFY ROW_NUMBER() OVER (PARTITION BY LEFT(a.value:"statisticDate", 10)::date ORDER BY extraction_date DESC) = 1