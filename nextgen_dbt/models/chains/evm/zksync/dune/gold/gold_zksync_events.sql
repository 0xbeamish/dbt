{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="ZKSYNC",
    group="zksync",
    snowflake_warehouse='ZKSYNC'
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_zksync_events") }}
