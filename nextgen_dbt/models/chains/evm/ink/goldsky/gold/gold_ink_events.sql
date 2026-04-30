{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="INK",
    group="ink",
    snowflake_warehouse='INK'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_ink_events") }}
