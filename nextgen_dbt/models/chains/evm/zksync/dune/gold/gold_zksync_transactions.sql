{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="ZKSYNC",
    group="zksync"
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_zksync_transactions") }}
