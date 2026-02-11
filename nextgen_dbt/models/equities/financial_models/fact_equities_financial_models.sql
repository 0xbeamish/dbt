{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_XS",
        schema="EQUITIES",
        tags=["nextgen_equities"]
    )
}}

select
    ticker,
    cik,
    fiscal_year,
    fiscal_period,
    metric,
    hierarchy,
    forecasted,
    value,
    currency,
    updated_at
from {{ source('raw', 'raw_equities_financial_models') }}