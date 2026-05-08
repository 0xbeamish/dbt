{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="MANTLE",
    group="mantle",
    snowflake_warehouse='NEXTGEN_MANTLE_SMALL'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_mantle_blocks") }}
