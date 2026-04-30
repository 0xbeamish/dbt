{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="PLUME",
    group="plume",
    snowflake_warehouse='PLUME'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_plume_blocks") }}
