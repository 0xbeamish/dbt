{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="SONEIUM",
    group="soneium",
    snowflake_warehouse='SONEIUM'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_soneium_blocks") }}
