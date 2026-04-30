{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="BASE",
    group="base",
    snowflake_warehouse='BASE'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_base_blocks") }}
