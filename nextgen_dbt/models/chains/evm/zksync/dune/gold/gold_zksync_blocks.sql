{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="ZKSYNC",
    group="zksync"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_zksync_blocks") }}
