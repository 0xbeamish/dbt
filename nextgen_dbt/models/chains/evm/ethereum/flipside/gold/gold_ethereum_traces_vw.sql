{{ config(
    alias="fact_traces_vw",
    materialized="view",
    database="GOLD",
    schema="ETHEREUM",
    group="ethereum",
    snowflake_warehouse='ETHEREUM'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_ethereum_traces") }}
