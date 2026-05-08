{{ config(
    alias="fact_native_transfers",
    materialized="view",
    database="GOLD",
    schema="NEAR",
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="near"
) }}

{# Gold layer: view pass-through from Bronze using
   gold_columns('nearvm','native_transfers'). #}

select
    {{ gold_columns('nearvm', 'native_transfers') }}
from {{ ref("bronze_near_native_transfers") }}
