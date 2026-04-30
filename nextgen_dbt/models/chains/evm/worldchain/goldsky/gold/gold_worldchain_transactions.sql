{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="WORLDCHAIN",
    group="worldchain",
    snowflake_warehouse='WORLDCHAIN'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_worldchain_transactions") }}
