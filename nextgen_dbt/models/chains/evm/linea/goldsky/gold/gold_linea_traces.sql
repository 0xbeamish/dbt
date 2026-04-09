{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="LINEA",
    group="linea"
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("silver_linea_traces") }}
