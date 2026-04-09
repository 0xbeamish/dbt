{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="PLASMA",
    group="plasma"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_plasma_blocks") }}
