{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="CODEX",
    group="codex",
    snowflake_warehouse='CODEX'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_codex_events") }}
