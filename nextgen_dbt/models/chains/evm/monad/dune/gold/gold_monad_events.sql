{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="MONAD",
    group="monad",
    snowflake_warehouse='MONAD'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_monad_events") }}
