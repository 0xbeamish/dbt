{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="CELO",
    group="celo",
    snowflake_warehouse='CELO'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_celo_blocks") }}
