{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="CELO",
    group="celo"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_celo_blocks") }}
