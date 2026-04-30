{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="ZKSYNC",
    group="zksync",
    snowflake_warehouse='ZKSYNC'
) }}

select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("bronze_zksync_traces") }}
