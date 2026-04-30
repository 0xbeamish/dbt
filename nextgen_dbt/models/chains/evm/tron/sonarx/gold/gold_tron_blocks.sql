{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="TRON",
    group="tron",
    snowflake_warehouse='TRON'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_tron_blocks") }}
