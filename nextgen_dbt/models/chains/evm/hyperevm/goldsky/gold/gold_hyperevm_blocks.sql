{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="HYPEREVM",
    group="hyperevm",
    snowflake_warehouse='HYPEREVM'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_hyperevm_blocks") }}
