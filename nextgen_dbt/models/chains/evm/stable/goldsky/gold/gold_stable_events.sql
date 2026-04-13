{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="STABLE",
    group="stable"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_stable_events") }}
