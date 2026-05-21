{{
    config(
        materialized="view",
        snowflake_warehouse="PLASMA",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select
    *
from {{ref("fact_plasma_stablecoin_transfers")}}