{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="KAIA",
    group="kaia",
    snowflake_warehouse='KAIA'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_kaia_traces") }}
