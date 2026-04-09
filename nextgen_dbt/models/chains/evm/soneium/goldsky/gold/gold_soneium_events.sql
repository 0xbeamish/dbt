{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="SONEIUM",
    group="soneium"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_soneium_events") }}
