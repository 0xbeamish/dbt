{{ config(
    alias="fact_token_transfers",
    materialized="view",
    database="GOLD",
    schema="TON",
    group="ton"
) }}

{# Gold layer: Simple view pass-through from Bronze (no Silver layer for TVM).
   Universal token_transfers (NOT stablecoin-scoped) — jetton transfer/mint/burn
   events sourced from ton-index RAW_TON_JETTON_EVENTS. #}

select
    {{ gold_columns('tvm', 'token_transfers') }}
from {{ ref("bronze_ton_token_transfers") }}
