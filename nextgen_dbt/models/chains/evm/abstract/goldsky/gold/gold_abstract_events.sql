{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="ABSTRACT",
    group="abstract",
    snowflake_warehouse='ABSTRACT'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_abstract_events") }}
