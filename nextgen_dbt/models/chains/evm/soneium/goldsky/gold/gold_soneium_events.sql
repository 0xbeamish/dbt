{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="SONEIUM",
    group="soneium",
    snowflake_warehouse='SONEIUM'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_soneium_events") }}
