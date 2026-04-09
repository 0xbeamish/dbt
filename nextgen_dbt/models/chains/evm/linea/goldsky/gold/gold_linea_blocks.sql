{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="LINEA",
    group="linea"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_linea_blocks") }}
