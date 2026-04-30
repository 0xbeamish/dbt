{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="UNICHAIN",
    group="unichain",
    snowflake_warehouse='UNICHAIN'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_unichain_blocks") }}
