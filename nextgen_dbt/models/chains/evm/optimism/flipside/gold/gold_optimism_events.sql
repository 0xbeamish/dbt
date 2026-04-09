{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="OPTIMISM",
    group="optimism"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_optimism_events") }}
