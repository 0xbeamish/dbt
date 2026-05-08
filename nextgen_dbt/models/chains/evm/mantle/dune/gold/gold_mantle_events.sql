{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="MANTLE",
    group="mantle",
    snowflake_warehouse='NEXTGEN_MANTLE_SMALL'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_mantle_events") }}
