{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="MANTLE",
    group="mantle",
    snowflake_warehouse='NEXTGEN_MANTLE_SMALL'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_mantle_traces") }}
