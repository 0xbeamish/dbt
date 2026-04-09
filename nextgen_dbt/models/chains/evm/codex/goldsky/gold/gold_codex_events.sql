{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="CODEX",
    group="codex"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_codex_events") }}
