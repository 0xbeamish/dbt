{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="OPTIMISM",
    group="optimism"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_optimism_blocks") }}
