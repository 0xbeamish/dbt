{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="BSC",
    group="bsc",
    snowflake_warehouse='BSC'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_bsc_blocks") }}
