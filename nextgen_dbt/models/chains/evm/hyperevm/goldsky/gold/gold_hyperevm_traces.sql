{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="HYPEREVM",
    group="hyperevm",
    snowflake_warehouse='HYPEREVM'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("silver_hyperevm_traces") }}
