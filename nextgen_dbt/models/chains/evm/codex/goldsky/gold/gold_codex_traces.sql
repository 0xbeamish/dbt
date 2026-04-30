{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="CODEX",
    group="codex",
    snowflake_warehouse='CODEX'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("silver_codex_traces") }}
