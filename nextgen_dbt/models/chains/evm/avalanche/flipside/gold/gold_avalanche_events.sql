{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="AVALANCHE",
    group="avalanche"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_avalanche_events") }}
