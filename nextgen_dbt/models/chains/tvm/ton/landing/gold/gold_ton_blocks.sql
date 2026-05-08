{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="TON",
    group="ton"
) }}

{# Gold layer: Simple view pass-through from Bronze (no Silver layer for TVM). #}

select
    {{ gold_columns('tvm', 'blocks') }}
from {{ ref("bronze_ton_blocks") }}
