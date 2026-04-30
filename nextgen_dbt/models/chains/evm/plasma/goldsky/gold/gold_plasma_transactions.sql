{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="PLASMA",
    group="plasma",
    snowflake_warehouse='PLASMA'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_plasma_transactions") }}
