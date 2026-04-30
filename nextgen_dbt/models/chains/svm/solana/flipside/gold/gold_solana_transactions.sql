{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="SOLANA",
    group="solana",
    snowflake_warehouse='SOLANA'
) }}

{# Gold layer: Simple view pass-through from Bronze (no Silver layer for SVM). #}

select
    {{ gold_columns('svm', 'transactions') }}
from {{ ref("bronze_solana_transactions") }}
