{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="LINEA",
    group="linea",
    snowflake_warehouse='LINEA'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_linea_events") }}
