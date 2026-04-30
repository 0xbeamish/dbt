{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="CELO",
    group="celo",
    snowflake_warehouse='CELO'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("silver_celo_traces") }}
