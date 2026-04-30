{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="CODEX",
    group="codex",
    snowflake_warehouse='CODEX'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_codex_blocks") }}
