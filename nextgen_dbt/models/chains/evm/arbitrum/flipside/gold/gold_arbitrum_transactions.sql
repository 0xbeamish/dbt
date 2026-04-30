{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="ARBITRUM",
    group="arbitrum",
    snowflake_warehouse='ARBITRUM'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_arbitrum_transactions") }}
