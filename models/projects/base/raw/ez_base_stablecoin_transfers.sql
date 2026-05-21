{{
    config(
        materialized="view",
        snowflake_warehouse="BASE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select
    *
from {{ref("fact_base_stablecoin_transfers")}}