{{
    config(
        materialized="table",
        snowflake_warehouse="UNISWAP_SM",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    
        enabled=false,)
}}

{{
    fact_daily_uniswap_tvl_by_token(
        "blast"
    )
}}