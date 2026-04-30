{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="SEI",
    group="sei",
    snowflake_warehouse='SEI'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_sei_transactions") }}
