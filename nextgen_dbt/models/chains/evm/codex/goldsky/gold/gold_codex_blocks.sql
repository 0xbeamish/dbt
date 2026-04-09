{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="CODEX",
    group="codex"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_codex_blocks") }}
