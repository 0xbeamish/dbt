{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="TEMPO",
    group="tempo"
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_tempo_transactions") }}
