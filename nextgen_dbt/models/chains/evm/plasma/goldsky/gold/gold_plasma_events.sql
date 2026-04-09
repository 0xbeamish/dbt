{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="PLASMA",
    group="plasma"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_plasma_events") }}
