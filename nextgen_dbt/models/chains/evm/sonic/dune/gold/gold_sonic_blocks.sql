{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="SONIC",
    group="sonic"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_sonic_blocks") }}
