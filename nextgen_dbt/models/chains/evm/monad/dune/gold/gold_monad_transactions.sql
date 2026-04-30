{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="MONAD",
    group="monad",
    snowflake_warehouse='MONAD'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_monad_transactions") }}
