{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="CODEX",
    group="codex",
    snowflake_warehouse='CODEX'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_codex_transactions") }}
