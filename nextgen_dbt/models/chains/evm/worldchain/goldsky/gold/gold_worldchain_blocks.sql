{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="WORLDCHAIN",
    group="worldchain"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_worldchain_blocks") }}
