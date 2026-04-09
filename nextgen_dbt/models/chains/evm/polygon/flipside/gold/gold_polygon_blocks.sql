{{ config(
    alias="fact_blocks",
    materialized="view",
    database="GOLD",
    schema="POLYGON",
    group="polygon"
) }}

select
    {{ gold_columns('evm', 'blocks') }}
from {{ ref("bronze_polygon_blocks") }}
