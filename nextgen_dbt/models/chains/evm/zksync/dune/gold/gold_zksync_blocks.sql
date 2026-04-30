{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="ZKSYNC",
    group="zksync",
    snowflake_warehouse='ZKSYNC'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_zksync_blocks") }}
