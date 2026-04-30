{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="TEMPO",
    group="tempo",
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_tempo_events") }}
