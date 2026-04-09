{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="BSC",
    group="bsc"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_bsc_events") }}
