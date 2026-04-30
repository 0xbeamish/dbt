{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="ARBITRUM",
    group="arbitrum",
    snowflake_warehouse='ARBITRUM'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_arbitrum_traces") }}
