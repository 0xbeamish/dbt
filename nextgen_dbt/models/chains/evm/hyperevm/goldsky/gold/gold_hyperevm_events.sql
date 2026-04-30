{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="HYPEREVM",
    group="hyperevm",
    snowflake_warehouse='HYPEREVM'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_hyperevm_events") }}
