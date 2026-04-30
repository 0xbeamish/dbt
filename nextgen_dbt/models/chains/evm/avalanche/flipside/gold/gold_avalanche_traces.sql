{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="AVALANCHE",
    group="avalanche",
    snowflake_warehouse='AVALANCHE'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_avalanche_traces") }}
