{{
    config(
        materialized="view",
        snowflake_warehouse="RIPPLE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select
    *
from {{ref("fact_ripple_stablecoin_transfers")}}