{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="SEI",
    group="sei",
    snowflake_warehouse='SEI'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_sei_events") }}
