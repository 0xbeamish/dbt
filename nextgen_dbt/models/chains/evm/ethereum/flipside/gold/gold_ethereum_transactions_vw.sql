{{ config(
    alias="fact_transactions_vw",
    materialized="view",
    database="GOLD",
    schema="ETHEREUM",
    group="ethereum",
    snowflake_warehouse='ETHEREUM'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("silver_ethereum_transactions") }}
