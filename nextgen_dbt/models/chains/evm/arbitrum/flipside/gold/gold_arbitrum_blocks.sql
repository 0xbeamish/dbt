{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="ARBITRUM",
    group="arbitrum",
    snowflake_warehouse='ARBITRUM'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_arbitrum_blocks") }}
