{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="BASE",
    group="base",
    snowflake_warehouse='BASE'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_base_transactions") }}
