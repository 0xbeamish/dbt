{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="ABSTRACT",
    group="abstract",
    snowflake_warehouse='ABSTRACT'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_abstract_transactions") }}
