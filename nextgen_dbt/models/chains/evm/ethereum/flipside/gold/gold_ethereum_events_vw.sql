{{ config(
    alias="fact_events_vw",
    materialized="view",
    database="GOLD",
    schema="ETHEREUM",
    group="ethereum",
    snowflake_warehouse='ETHEREUM'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_ethereum_events") }}
