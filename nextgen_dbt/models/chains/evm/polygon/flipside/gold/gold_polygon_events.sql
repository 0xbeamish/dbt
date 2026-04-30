{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="POLYGON",
    group="polygon",
    snowflake_warehouse='POLYGON'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_polygon_events") }}
