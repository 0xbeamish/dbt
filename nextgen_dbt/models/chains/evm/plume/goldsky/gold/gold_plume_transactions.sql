{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="PLUME",
    group="plume",
    snowflake_warehouse='PLUME'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_plume_transactions") }}
