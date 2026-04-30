{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="AVALANCHE",
    group="avalanche",
    snowflake_warehouse='AVALANCHE'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_avalanche_transactions") }}
