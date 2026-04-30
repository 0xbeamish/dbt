{{ config(
    alias="fact_stablecoin_address_balances",
    materialized="view",
    database="GOLD",
    schema="SOLANA",
    group="solana",
    snowflake_warehouse='SOLANA'
) }}

{# Gold layer: Simple view pass-through from Bronze (no Silver layer for SVM). #}

select
    {{ gold_columns('svm', 'address_balances') }}
from {{ ref("bronze_solana_stablecoin_address_balances") }}
