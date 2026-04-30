{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="BASE",
    group="base",
    snowflake_warehouse='BASE'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_base_traces") }}
