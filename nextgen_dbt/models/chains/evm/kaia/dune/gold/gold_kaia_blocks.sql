{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="KAIA",
    group="kaia"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_kaia_blocks") }}
