{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="PLASMA",
    group="plasma",
    snowflake_warehouse='PLASMA'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_plasma_blocks") }}
