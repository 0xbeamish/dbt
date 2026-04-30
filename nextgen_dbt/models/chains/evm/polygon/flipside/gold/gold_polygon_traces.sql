{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="POLYGON",
    group="polygon",
    snowflake_warehouse='POLYGON'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_polygon_traces") }}
