{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="BASE",
    group="base",
    snowflake_warehouse='BASE'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_base_events") }}
