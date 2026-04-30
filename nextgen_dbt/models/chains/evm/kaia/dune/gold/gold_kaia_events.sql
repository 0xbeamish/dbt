{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="KAIA",
    group="kaia",
    snowflake_warehouse='KAIA'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_kaia_events") }}
