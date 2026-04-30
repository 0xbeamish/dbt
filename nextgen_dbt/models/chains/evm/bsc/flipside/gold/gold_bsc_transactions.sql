{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="BSC",
    group="bsc",
    snowflake_warehouse='BSC'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_bsc_transactions") }}
