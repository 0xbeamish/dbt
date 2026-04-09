{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="CODEX",
    group="codex"
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("silver_codex_traces") }}
