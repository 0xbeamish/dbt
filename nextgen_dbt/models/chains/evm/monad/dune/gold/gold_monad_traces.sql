{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="MONAD",
    group="monad",
    snowflake_warehouse='MONAD'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_monad_traces") }}
