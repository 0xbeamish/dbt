{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="ABSTRACT",
    group="abstract",
    snowflake_warehouse='ABSTRACT'
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_abstract_blocks") }}
