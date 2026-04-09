{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="UNICHAIN",
    group="unichain"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_unichain_events") }}
