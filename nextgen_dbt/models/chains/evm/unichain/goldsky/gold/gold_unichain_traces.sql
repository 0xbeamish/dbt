{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="UNICHAIN",
    group="unichain",
    snowflake_warehouse='UNICHAIN'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("silver_unichain_traces") }}
