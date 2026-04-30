{{ config(materialized="table", snowflake_warehouse='COMMON') }}
select *
from {{ ref("fact_coingecko_token_metadata") }}
