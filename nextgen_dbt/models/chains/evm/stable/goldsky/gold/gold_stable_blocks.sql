{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="STABLE",
    group="stable",
    snowflake_warehouse='NEXTGEN_STABLE_SMALL'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_stable_blocks") }}
