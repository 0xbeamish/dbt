{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="TRON",
    group="tron",
    snowflake_warehouse='TRON'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_tron_transactions") }}
