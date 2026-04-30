{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="BSC",
    group="bsc",
    snowflake_warehouse='BSC'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_bsc_traces") }}
