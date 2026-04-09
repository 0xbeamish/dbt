{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="TRON",
    group="tron"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_tron_events") }}
