{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="STABLE",
    group="stable"
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_stable_transactions") }}
