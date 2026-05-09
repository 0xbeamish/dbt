{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="KATANA",
    group="katana",
    snowflake_warehouse='NEXTGEN_KATANA_SMALL'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_katana_transactions") }}
