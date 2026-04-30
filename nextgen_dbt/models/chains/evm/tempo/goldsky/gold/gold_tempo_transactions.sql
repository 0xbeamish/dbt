{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="TEMPO",
    group="tempo",
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL'
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_tempo_transactions") }}
