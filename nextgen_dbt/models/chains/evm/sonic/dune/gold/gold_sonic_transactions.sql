{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="SONIC",
    group="sonic"
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_sonic_transactions") }}
