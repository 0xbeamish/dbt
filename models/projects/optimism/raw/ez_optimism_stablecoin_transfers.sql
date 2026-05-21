{{
    config(
        materialized="view",
        snowflake_warehouse="optimism",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select
    *
from {{ref("fact_optimism_stablecoin_transfers")}}