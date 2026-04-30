{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="SONIC",
    group="sonic",
    snowflake_warehouse='SONIC'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_sonic_events") }}
