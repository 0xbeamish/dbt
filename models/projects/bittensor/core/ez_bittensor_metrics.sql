-- depends_on {{ ref("fact_bittensor_reg_recycles") }}
-- depends_on {{ ref("fact_bittensor_tao_txns") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="BITTENSOR",
        database="bittensor",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    date_spine as (
        select date
        from {{ ref('dim_date_spine') }}
        where date >= '2023-03-20' and date <= sysdate()
    )
    , registration_recycles as (
        SELECT 
            date
            , total_recycled_tao
        FROM {{ ref("fact_bittensor_reg_recycles") }}
    )
    , tao_txns as (
        SELECT 
            date
            , amount_tao_deposited
            , deposits
            , amount_tao_withdrawn
            , withdrawals
            , txn_fee_recycled
            , txns
        FROM {{ ref("fact_bittensor_tao_txns") }}
    )
    , market_data as ({{ get_coingecko_metrics('bittensor') }})

select
    ds.date
    , 'bittensor' AS artemis_id

    -- Market Data
    , md.price
    , md.market_cap
    , md.fdmc
    , md.token_volume

    -- Usage Data
    , tao_txns.txns
    , tao_txns.deposits
    , tao_txns.withdrawals
    
    -- Transaction/Transfer Data
    , tao_txns.amount_tao_deposited as inflows_native
    , tao_txns.amount_tao_withdrawn as outflows_native
    , tao_txns.txn_fee_recycled as txn_fee_recycles_native
    , registration_recycles.total_recycled_tao
    
    -- Financial Statements
    , 0 AS passive_revenue -- no TAO is ever burned
    , coalesce(registration_recycles.total_recycled_tao, 0) + coalesce(tao_txns.txn_fee_recycled, 0) AS total_recycled_native
    , total_recycled_native * md.price AS active_revenue
    , active_revenue + passive_revenue AS revenue 
    
    --Developer Data
    -- , weekly_commits_core_ecosystem
    -- , weekly_commits_sub_ecosystem
    -- , weekly_developers_core_ecosystem
    -- , weekly_developers_sub_ecosystem

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join registration_recycles on ds.date = registration_recycles.date
left join tao_txns on ds.date = tao_txns.date
left join market_data md on ds.date = md.date
where true
{{ ez_metrics_incremental("ds.date", backfill_date) }}
and ds.date < to_date(sysdate())
