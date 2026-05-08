{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="NEAR",
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="near"
) }}

{# Gold layer: view pass-through from Bronze using gold_columns('nearvm','blocks').
   No silver layer — Bronze is already standardized. #}

select
    {{ gold_columns('nearvm', 'blocks') }}
from {{ ref("bronze_near_blocks") }}
