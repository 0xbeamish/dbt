{{
    config(
        materialized="table",
        database="SILVER",
        snowflake_warehouse="EQUITIES_XS",
        schema="EQUITIES",
        tags=["nextgen_equities_pricing"]
    )
}}

select
    date,
    ticker,
    close,
    low,
    high,
    volume,
    transactions
from {{ source('MASSIVE_PIPELINE', 'RAW_MASSIVE_STOCK_HISTORICAL_DAILY_PRICE') }}
