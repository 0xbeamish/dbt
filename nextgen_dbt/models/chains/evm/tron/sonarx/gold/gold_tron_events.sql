{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="TRON",
    group="tron",
    snowflake_warehouse='TRON'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_tron_events") }}
