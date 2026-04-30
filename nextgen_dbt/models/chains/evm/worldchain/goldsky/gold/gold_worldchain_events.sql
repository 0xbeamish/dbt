{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="WORLDCHAIN",
    group="worldchain",
    snowflake_warehouse='WORLDCHAIN'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_worldchain_events") }}
