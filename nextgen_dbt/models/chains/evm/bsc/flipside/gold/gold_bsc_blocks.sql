{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="BSC",
    group="bsc"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_bsc_blocks") }}
