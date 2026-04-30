{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="BERACHAIN",
    group="berachain",
    snowflake_warehouse='BERACHAIN'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_berachain_blocks") }}
