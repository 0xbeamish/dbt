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
    primer_version,
    section,
    content,
    generated_at,
    updated_at
from {{ source('raw', 'raw_equities_investment_primers') }}
