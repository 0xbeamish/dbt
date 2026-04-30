{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="OPTIMISM",
    group="optimism",
    snowflake_warehouse='OPTIMISM'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_optimism_transactions") }}
