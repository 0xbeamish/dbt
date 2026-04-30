{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="SEI",
    group="sei",
    snowflake_warehouse='SEI'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_sei_blocks") }}
