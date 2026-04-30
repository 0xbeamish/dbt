{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="UNICHAIN",
    group="unichain",
    snowflake_warehouse='UNICHAIN'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_unichain_transactions") }}
