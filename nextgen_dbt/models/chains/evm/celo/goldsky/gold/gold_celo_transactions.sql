{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="CELO",
    group="celo",
    snowflake_warehouse='CELO'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("silver_celo_transactions") }}
