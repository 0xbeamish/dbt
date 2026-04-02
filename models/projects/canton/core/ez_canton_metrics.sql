{{
    config(
        materialized='incremental',
        snowflake_warehouse='CANTON',
        database='RESULTS',
        schema='EZ_METRICS',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var('backfill_columns', []),
        merge_exclude_columns=['created_on'] if not var('backfill_columns', []) else none,
        full_refresh=false,
        group="chain_ez_metrics",
        tags=['chain_ez_metrics', 'ai_agent_enabled', 'production']
    )
}}

{% set backfill_date = var('backfill_date', None) %}

with market_data as (
    {{ get_coingecko_metrics('canton-network') }}
)
, txn_data as (
    select date, txns
    from {{ ref('fact_canton_transaction_count') }}
)
, dau_data as (
    select date, dau
    from {{ ref('fact_canton_daily_active_users') }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'market_data',
            'txn_data',
            'dau_data'
        ]
    ) }}
)

select
    date_spine.date
    , 'canton' as artemis_id

    -- Standardized Metrics

    -- Chain Activity
    , txn_data.txns as chain_txns
    , txn_data.txns as txns
    , dau_data.dau as chain_dau
    , dau_data.dau as dau

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join market_data using (date)
left join txn_data using (date)
left join dau_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date, custom_healing_days=7) }}
and date_spine.date < to_date(sysdate())
