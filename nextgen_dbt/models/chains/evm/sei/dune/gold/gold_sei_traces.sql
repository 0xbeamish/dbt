{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="SEI",
    group="sei",
    snowflake_warehouse='SEI'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_sei_traces") }}
