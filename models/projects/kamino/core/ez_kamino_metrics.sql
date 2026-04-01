{{
    config(
        materialized="incremental",
        snowflake_warehouse="KAMINO",
        database="kamino",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine")}}
        WHERE date >= '2023-11-01' AND date < to_date(sysdate())
    )
    , klend_fees_and_revenue AS (
       SELECT
            date,
            klend_fees_usd AS fees,
            klend_revenue_usd AS revenue
        FROM {{ ref("fact_kamino_fees_and_revenues") }}
    )
    , kamino_transactions AS (
        SELECT
            date,
            tx_count AS txn,
            dau
        FROM {{ ref("dim_kamino_transactions") }}
    )

    , market_data AS (
        {{ get_coingecko_metrics('kamino') }}
    )
    , lending_metrics AS (
        SELECT
            date,
            sum(borrow_tvl) as borrow_tvl
            , sum(deposit_tvl) as deposit_tvl
            , sum(tvl) as tvl
            -- , sum(daily_interest_accrued) as interest_accrued
        FROM {{ ref("agg_kamino_metrics_by_token_daily") }}
        GROUP BY date
    )
    , token_incentives AS (
        SELECT
            date,
            sum(amount_native) as amount_native
            , sum(amount) as amount
        FROM {{ ref("fact_kamino_token_incentives") }}
        GROUP BY date
    )

    SELECT
        date_spine.date
        , 'kamino' AS artemis_id

        -- Market Data
        , market_data.price
        , market_data.market_cap
        , market_data.fdmc
        , market_data.token_volume

        -- Usage Data
        , kamino_transactions.dau AS lending_dau
        , kamino_transactions.dau
        , kamino_transactions.txn AS lending_txns
        , kamino_transactions.txn AS txns
        , lending_metrics.borrow_tvl as lending_loans
        , lending_metrics.deposit_tvl as lending_deposits
        , lending_metrics.tvl as tvl

        -- Fee Data
        , klend_fees_and_revenue.fees AS lending_fees
        , klend_fees_and_revenue.fees

        -- Financial Statements
        , klend_fees_and_revenue.revenue as passive_revenue
        , klend_fees_and_revenue.revenue
        , token_incentives.amount as token_incentives
        , token_incentives.amount as expenses
        , coalesce(klend_fees_and_revenue.revenue, 0) - coalesce(token_incentives.amount, 0) as earnings

        -- Turnover Data
        , market_data.token_turnover_circulating
        , market_data.token_turnover_fdv

        -- Timestamp Columns
        , sysdate() as created_on
        , sysdate() as modified_on
    FROM date_spine
    LEFT JOIN klend_fees_and_revenue USING (date)
    LEFT JOIN market_data USING (date)
    LEFT JOIN kamino_transactions USING (date)
    LEFT JOIN lending_metrics USING (date)
    LEFT JOIN token_incentives USING (date)
    WHERE true
    -- Using 5-day lookback due to Allez Labs API delays (can be >3 days)
    {{ ez_metrics_incremental('date_spine.date', backfill_date,custom_healing_days=5) }}
    AND date_spine.date < to_date(sysdate())
