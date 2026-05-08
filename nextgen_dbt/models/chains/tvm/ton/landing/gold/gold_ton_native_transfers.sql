{{ config(
    alias="fact_native_transfers",
    materialized="view",
    database="GOLD",
    schema="TON",
    group="ton"
) }}

{# Gold layer: Simple view pass-through from Bronze (no Silver layer for TVM).
   TON native_transfers currently scoped to gas-fee flows (one row per tx).
   True peer-to-peer native-TON transfers require a messages AVRO feed that
   is not yet exposed to this project; extensible when that feed becomes
   available. #}

select
    {{ gold_columns('tvm', 'native_transfers') }}
from {{ ref("bronze_ton_native_transfers") }}
