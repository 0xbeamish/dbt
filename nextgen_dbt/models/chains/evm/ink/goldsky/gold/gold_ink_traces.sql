{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="INK",
    group="ink",
    snowflake_warehouse='INK'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("silver_ink_traces") }}
