{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="BERACHAIN",
    group="berachain"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_berachain_events") }}
