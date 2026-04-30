{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="STABLE",
    group="stable",
    snowflake_warehouse='NEXTGEN_STABLE_SMALL'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_stable_events") }}
