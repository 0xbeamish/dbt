{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="SONEIUM",
    group="soneium"
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_soneium_transactions") }}
