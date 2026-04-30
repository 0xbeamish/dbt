{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="SONIC",
    group="sonic",
    snowflake_warehouse='SONIC'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_sonic_traces") }}
