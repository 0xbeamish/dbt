{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="KAIA",
    group="kaia",
    snowflake_warehouse='KAIA'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_kaia_transactions") }}
