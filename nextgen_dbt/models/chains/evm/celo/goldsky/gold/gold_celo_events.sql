{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="CELO",
    group="celo"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_celo_events") }}
