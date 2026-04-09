{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="OPTIMISM",
    group="optimism"
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_optimism_traces") }}
