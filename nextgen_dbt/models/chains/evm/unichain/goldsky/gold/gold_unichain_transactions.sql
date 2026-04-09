{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="UNICHAIN",
    group="unichain"
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_unichain_transactions") }}
