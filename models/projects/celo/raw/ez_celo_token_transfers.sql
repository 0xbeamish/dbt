{{
    config(
        materialized="view",
        snowflake_warehouse="CELO",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select *
from {{ ref('fact_celo_token_transfers') }}
where block_timestamp < to_date(sysdate())