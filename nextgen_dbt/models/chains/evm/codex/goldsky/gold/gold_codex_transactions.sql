{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="CODEX",
    group="codex"
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_codex_transactions") }}
