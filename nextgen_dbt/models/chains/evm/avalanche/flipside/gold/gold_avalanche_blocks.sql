{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="AVALANCHE",
    group="avalanche",
    snowflake_warehouse='AVALANCHE'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_avalanche_blocks") }}
