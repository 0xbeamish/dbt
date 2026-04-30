{{ config(
    alias="fact_traces",
    materialized="view",
    database="GOLD",
    schema="ETHEREUM",
    group="ethereum",
    snowflake_warehouse='ETHEREUM'
) }}

-- Sources from silver_ethereum_traces (re-enabled 2026-04) to include synthetic genesis traces.
-- Silver unions bronze_ethereum_traces with bronze_ethereum_genesis_traces on full-refresh.
select
    {{ gold_columns('evm', 'traces') }}
from {{ ref("silver_ethereum_traces") }}
