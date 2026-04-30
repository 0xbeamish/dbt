{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="WORLDCHAIN",
    group="worldchain",
    snowflake_warehouse='WORLDCHAIN'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_worldchain_blocks") }}
