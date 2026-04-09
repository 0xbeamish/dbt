{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="MONAD",
    group="monad"
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_monad_transactions") }}
