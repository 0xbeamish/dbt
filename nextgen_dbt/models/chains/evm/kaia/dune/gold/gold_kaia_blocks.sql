{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="KAIA",
    group="kaia",
    snowflake_warehouse='KAIA'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_kaia_blocks") }}
