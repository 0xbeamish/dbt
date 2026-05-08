{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="MANTLE",
    group="mantle",
    snowflake_warehouse='NEXTGEN_MANTLE_SMALL'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_mantle_transactions") }}
