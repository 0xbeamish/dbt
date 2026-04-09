{{ config(
    alias="fact_transactions",
    materialized="view",
    database="GOLD",
    schema="POLYGON",
    group="polygon"
) }}

select
    {{ gold_columns('evm', 'transactions') }}
from {{ ref("bronze_polygon_transactions") }}
