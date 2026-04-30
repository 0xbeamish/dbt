{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="PLASMA",
    group="plasma",
    snowflake_warehouse='PLASMA'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("silver_plasma_traces") }}
