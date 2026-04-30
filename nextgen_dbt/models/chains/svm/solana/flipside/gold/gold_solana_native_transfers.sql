{{ config(
    alias="fact_native_transfers",
    materialized="view",
    database="GOLD",
    schema="SOLANA",
    group="solana",
    snowflake_warehouse='SOLANA'
) }}

{# Gold layer: Simple view pass-through from Bronze (no Silver layer for SVM). #}

select
    {{ gold_columns('svm', 'native_transfers') }}
from {{ ref("bronze_solana_native_transfers") }}
