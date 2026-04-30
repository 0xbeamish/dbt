{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="WORLDCHAIN",
    group="worldchain",
    snowflake_warehouse='WORLDCHAIN'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("silver_worldchain_traces") }}
