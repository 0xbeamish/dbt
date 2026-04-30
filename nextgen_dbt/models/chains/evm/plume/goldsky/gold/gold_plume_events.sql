{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="PLUME",
    group="plume",
    snowflake_warehouse='PLUME'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_plume_events") }}
