{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="TON",
    group="ton"
) }}

{# Gold layer: Simple view pass-through from Bronze (no Silver layer for TVM). #}

select
    {{ gold_columns('tvm', 'transactions') }}
from {{ ref("bronze_ton_transactions") }}
