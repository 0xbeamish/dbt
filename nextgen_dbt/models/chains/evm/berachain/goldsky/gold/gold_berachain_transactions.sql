{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="BERACHAIN",
    group="berachain",
    snowflake_warehouse='BERACHAIN'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_berachain_transactions") }}
