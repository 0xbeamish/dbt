{{
    config(
        materialized="view",
        snowflake_warehouse="RAINBOW_BRIDGE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}


select *
from {{ref('fact_rainbow_bridge_transfers')}}