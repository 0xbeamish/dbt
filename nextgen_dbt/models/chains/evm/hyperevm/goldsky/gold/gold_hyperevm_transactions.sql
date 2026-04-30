{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="HYPEREVM",
    group="hyperevm",
    snowflake_warehouse='HYPEREVM'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_hyperevm_transactions") }}
