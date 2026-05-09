{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="KATANA",
    group="katana",
    snowflake_warehouse='NEXTGEN_KATANA_SMALL'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_katana_events") }}
