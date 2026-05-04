{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_XS",
        schema="EQUITIES",
        tags=["nextgen_equities_historical_pricing", "ai_agent_enabled"],
        group="nextgen_equities_historical_pricing"
    )
}}

select * from {{ source('EQUITIES_V2', 'PRICES_DAILY_HISTORICAL') }}
