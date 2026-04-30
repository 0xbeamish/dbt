{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="TEMPO",
    group="tempo",
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_tempo_blocks") }}
