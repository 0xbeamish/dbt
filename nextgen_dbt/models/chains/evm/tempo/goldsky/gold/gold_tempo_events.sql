{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="TEMPO",
    group="tempo"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_tempo_events") }}
