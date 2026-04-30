{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="INK",
    group="ink",
    snowflake_warehouse='INK'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_ink_transactions") }}
