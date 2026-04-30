{{ config(
    alias="fact_blocks_vw",
    materialized="view",
    database="GOLD",
    schema="ETHEREUM",
    group="ethereum",
    snowflake_warehouse='ETHEREUM'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_ethereum_blocks") }}
