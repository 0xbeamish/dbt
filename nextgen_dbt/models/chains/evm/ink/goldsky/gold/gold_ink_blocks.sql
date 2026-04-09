{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="INK",
    group="ink"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_ink_blocks") }}
