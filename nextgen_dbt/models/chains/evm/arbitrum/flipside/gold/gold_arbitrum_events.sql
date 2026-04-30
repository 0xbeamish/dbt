{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="ARBITRUM",
    group="arbitrum",
    snowflake_warehouse='ARBITRUM'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_arbitrum_events") }}
