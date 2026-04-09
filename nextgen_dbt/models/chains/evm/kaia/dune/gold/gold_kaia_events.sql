{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="KAIA",
    group="kaia"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_kaia_events") }}
