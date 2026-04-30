{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="OPTIMISM",
    group="optimism",
    snowflake_warehouse='OPTIMISM'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_optimism_blocks") }}
