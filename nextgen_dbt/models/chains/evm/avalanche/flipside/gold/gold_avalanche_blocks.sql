{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="AVALANCHE",
    group="avalanche"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_avalanche_blocks") }}
