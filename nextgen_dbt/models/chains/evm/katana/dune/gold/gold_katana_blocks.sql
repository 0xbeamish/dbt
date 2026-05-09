{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="KATANA",
    group="katana",
    snowflake_warehouse='NEXTGEN_KATANA_SMALL'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_katana_blocks") }}
