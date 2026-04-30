{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="LINEA",
    group="linea",
    snowflake_warehouse='LINEA'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("silver_linea_traces") }}
