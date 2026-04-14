{{ config(
    alias="fact_address_balances",
    materialized="view",
    database="GOLD",
    schema="SOLANA",
    group="solana"
) }}

{# Gold layer: Simple view pass-through from Bronze (no Silver layer for SVM). #}

select * from {{ ref("bronze_solana_address_balances") }}
