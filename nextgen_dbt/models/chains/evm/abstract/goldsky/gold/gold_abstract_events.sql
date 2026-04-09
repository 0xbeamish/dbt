{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="ABSTRACT",
    group="abstract"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_abstract_events") }}
