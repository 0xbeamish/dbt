{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="LINEA",
    group="linea",
    snowflake_warehouse='LINEA'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_linea_transactions") }}
