{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="MONAD",
    group="monad",
    snowflake_warehouse='MONAD'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_monad_blocks") }}
