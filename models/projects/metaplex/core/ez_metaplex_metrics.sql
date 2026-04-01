{{
    config(
        materialized="incremental",
        snowflake_warehouse="metaplex",
        database="metaplex",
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

-- 2020-10-25
with date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date between date('2021-03-29') and to_date(sysdate())
)
, revenue as (
    select
        date
        , sum(revenue_usd) as revenue_usd
    from {{ ref("fact_metaplex_revenue") }}
    group by 1
)
, buybacks as (
    select
        date
        , coalesce(buyback, 0) as buyback
        , coalesce(buyback_native, 0) as buyback_native
    from {{ ref("fact_metaplex_buybacks") }}
)
, active_wallets as (
    select
        date
        , sum(daily_active_users) as dau
    from {{ ref("fact_metaplex_active_wallets") }}
    group by 1
)
, unique_signers as (
    select
        date
        , sum(unique_signers) as unique_signers
    from {{ ref("fact_metaplex_unique_signers") }}
    group by 1
)
, new_holders as (
    select
        date
        , sum(daily_new_holders) as daily_new_holders
    from {{ ref("fact_metaplex_new_holders") }}
    group by 1
)
, transactions as (
    select
        date
        , sum(daily_signed_transactions) as txns
    from {{ ref("fact_metaplex_transaction_counts") }}
    group by 1
)
, mints as (
    select
        date
        , coalesce(daily_mints, 0) as daily_mints
        , coalesce(cumulative_mints, 0) as cumulative_mints
    from {{ ref("fact_metaplex_assets_minted") }}
)
, market_metrics as (
    {{ get_coingecko_metrics('metaplex') }}
)
, supply as (
    select
        date
        , coalesce(premine_unlocks_native, 0) as premine_unlocks_native
        , coalesce(net_supply_change_native, 0) as net_supply_change_native
        , coalesce(circulating_supply_native, 0) as circulating_supply_native
    from {{ ref("fact_metaplex_supply_data") }}
)

SELECT
    date_spine.date
    , 'metaplex' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume as token_volume

    -- Usage Data
    , active_wallets.dau as nft_dau
    , active_wallets.dau as dau
    , transactions.txns as nft_txns
    , transactions.txns as txns
    , unique_signers.unique_signers as unique_signers
    , new_holders.daily_new_holders as daily_new_holders

    -- Fee Data
    , revenue.revenue_usd as nft_fees
    , revenue.revenue_usd as fees
    , 0.5 * revenue.revenue_usd as treasury_fee_allocation
    , buybacks.buyback as buybacks -- 50% of fees (ie all of revenue) go to buybacks but buybacks are done in batches, at the time of the buyback

    -- Financial Statements
    , revenue.revenue_usd as revenue -- Fees & Revenue are same - 50% fees go to buybacks | the other 50% goes to dao treasury.
    , revenue.revenue_usd as passive_revenue

    -- Supply Data
    , mints.daily_mints as gross_emissions_native
    , supply.premine_unlocks_native
    , supply.net_supply_change_native
    , supply.circulating_supply_native

    -- Turnover Data
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN market_metrics USING (date)
LEFT JOIN revenue USING (date)
LEFT JOIN buybacks USING (date)
LEFT JOIN mints USING (date)
LEFT JOIN active_wallets USING (date)
LEFT JOIN transactions USING (date)
LEFT JOIN unique_signers USING (date)
LEFT JOIN new_holders USING (date)
LEFT JOIN supply USING (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
