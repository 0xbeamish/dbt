{{
    config(
        materialized="incremental",
        snowflake_warehouse="JUPITER",
        database="jupiter",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        full_refresh=var("full_refresh", false),
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with fundamentals as (
    select
        date,
        -- Fees
        SUM(CASE WHEN trade_type = 'perps' THEN fees ELSE 0 END) as perp_fees, -- Perps specific metric
        SUM(CASE WHEN trade_type = 'aggregator' THEN fees ELSE 0 END) as aggregator_fees, -- Aggregator specific metric
        SUM(CASE WHEN trade_type = 'dca' THEN fees ELSE 0 END) as dca_fees,
        SUM(CASE WHEN trade_type = 'limit_order' THEN fees ELSE 0 END) as limit_order_fees,
        sum(fees) as fees,
        -- Revenue
        sum(CASE WHEN trade_type = 'perps' THEN revenue ELSE 0 END) as perp_revenue, -- Perps specific metric
        sum(CASE WHEN trade_type = 'aggregator' THEN revenue ELSE 0 END) as aggregator_revenue, -- Aggregator specific metric
        sum(CASE WHEN trade_type = 'dca' THEN revenue ELSE 0 END) as dca_revenue,
        sum(CASE WHEN trade_type = 'limit_order' THEN revenue ELSE 0 END) as limit_order_revenue,
        sum(revenue) as revenue,
        -- Supply Side Revenue
        sum(CASE WHEN trade_type = 'perps' THEN supply_side_revenue ELSE 0 END) as perp_supply_side_revenue,
        SUM(CASE WHEN trade_type = 'perps' THEN supply_side_revenue ELSE 0 END) as primary_supply_side_revenue,
        sum(supply_side_revenue) as total_supply_side_revenue,
        -- Volume
        sum(CASE WHEN trade_type = 'perps' THEN volume ELSE 0 END) as trading_volume, -- Perps specific metric
        sum(CASE WHEN trade_type = 'aggregator' THEN volume ELSE 0 END) as aggregator_volume, -- Aggregator specific metric
        sum(CASE WHEN trade_type = 'dca' THEN volume ELSE 0 END) as dca_volume,
        sum(CASE WHEN trade_type = 'limit_order' THEN volume ELSE 0 END) as limit_order_volume,
        sum(volume) as volume,
        -- Txns
        sum(CASE WHEN trade_type = 'aggregator' THEN txns ELSE 0 END) as aggregator_txns,
        sum(CASE WHEN trade_type = 'perps' THEN txns ELSE 0 END) as perp_txns,
        sum(CASE WHEN trade_type = 'dca' THEN txns ELSE 0 END) as dca_txns,
        sum(CASE WHEN trade_type = 'limit_order' THEN txns ELSE 0 END) as limit_order_txns,
        sum(txns) as txns,
        -- DAU
        sum(CASE WHEN trade_type = 'perps' THEN dau ELSE 0 END) as unique_traders, -- Perps specific metric
        sum(CASE WHEN trade_type = 'aggregator' THEN dau ELSE 0 END) as aggregator_unique_traders, -- Aggregator specific metric
        sum(dau) as dau
    from {{ ref("fact_jupiter_all_trade_metrics") }}
    group by 1
)
, aggregator_volume_data as (
select
        date,
        overall as dune_jup_agg_volume_overall,
        single as dune_jup_agg_volume_single
    from {{ ref("fact_jupiter_aggregator_metrics") }}
)
, daily_open_interest_data as (
    select
        date,
        sum(open_interest_usd) as open_interest
    from {{ ref("fact_jupiter_perps_markets") }}
    group by date
)
, daily_supply_data as (
    select
        date,
        0 as emissions_native,
        premine_unlocks as premine_unlocks_native,
        0 as burns_native    
    from {{ ref("fact_jupiter_premine_unlocks") }}
)
, date_spine as (
    select
        date
    from {{ ref("dim_date_spine") }}
    where date between (select min(date) from fundamentals) and (to_date(sysdate()))
)
, perps_tvl as (
    select
        date,
            sum(balance) as perp_tvl
        from {{ ref("fact_jupiter_perps_tvl") }}
        where balance > 2 and balance is not null
        group by date
)
, lst_tvl as (
    select
        date,
        sum(balance) as lst_tvl,
        sum(balance_native) as lst_tvl_native
    from {{ ref("fact_jupiter_lst_tvl") }}
    where balance_native > 2 and balance_native is not null
    group by date
)
, lend_metrics as (
    select
        date,
        tvl,
        supply,
        borrow
    from {{ ref("fact_jupiter_lend_metrics") }}
)   
, tvl as (
    select
        date,
        perp_tvl,
        lst_tvl,
        lend_metrics.tvl as lend_tvl,
        coalesce(perp_tvl, 0) + (coalesce(lst_tvl, 0)) + (coalesce(lend_metrics.tvl, 0)) as tvl
    from perps_tvl
    left join lst_tvl using (date)
    left join lend_metrics using (date)
)
, market_metrics as ({{ get_coingecko_metrics("jupiter-exchange-solana") }}
)
, solana_price as ({{ get_coingecko_metrics("solana") }}
)
, other_revenue AS (
    select
        s.date,
        s.total_jup_studio_revenue_usd as studio_revenue,
        s.total_fees                   as studio_fees,
        s.total_referral_fees_usd      as referral_fees,
        a.usd_revenue                  as ape_revenue,
        st.usd_revenue                 as staking_revenue
    from {{ ref("fact_jupiter_studio_fee") }} s
    left join {{ ref("fact_jupiter_staking_fee") }} st
        on s.date = st.date
    left join {{ ref("fact_jupiter_ape_pro_fee") }} a
        on s.date = a.date
), supply_data AS (
    SELECT
        date,
        case when buyback_daily < 0 then 0 else buyback_daily end as buyback_daily,
        max_supply,
        total_supply,
        issued_supply,
        circulating_supply
    FROM {{ ref('fact_jupiter_supply') }}
), monthly_jupiter_revenue_data as (
    SELECT
        date_trunc('month', ds.date) as date
        , sum(revenue) as monthly_holder_revenue
        , sum((coalesce(daily_supply_data.emissions_native, 0) + coalesce(daily_supply_data.premine_unlocks_native, 0)) * market_metrics.price) as monthly_net_emissions
        , monthly_holder_revenue - monthly_net_emissions as tokenholder_value_accrual
        , monthly_net_emissions / monthly_holder_revenue as net_emissions_to_holder_revenue
    FROM date_spine as ds
    left join market_metrics using (date)
    left join fundamentals f using (date)
    left join daily_supply_data using (date)
    group by 1
)
, treasury_data as (
    select
        date,
        jup_dao as own_token_treasury_native,
        jup_dao * market_metrics.price as own_token_treasury,
        jup_dao * market_metrics.price as treasury,
        0 as net_treasury
    from {{ ref('fact_jupiter_supply_balances_daily') }}
    left join market_metrics using (date)
)

select
    date_spine.date
    , 'jupiter' as artemis_id
    -- Standardized Metrics
    --Market Metrics
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Metrics
    , aggregator_volume_data.dune_jup_agg_volume_overall as aggregator_volume_originated
    , case 
        when date < '2025-08-01' then f.aggregator_volume 
        else aggregator_volume_data.dune_jup_agg_volume_single -- Our Jupiter data has been broken since about 2025-08-01
        end as aggregator_volume
    , f.trading_volume as perp_volume
    , f.dca_volume
    , f.limit_order_volume

    , f.aggregator_txns
    , f.perp_txns
    , f.dca_txns
    , f.limit_order_txns
    , f.txns

    , f.unique_traders as perp_dau
    , f.aggregator_unique_traders as aggregator_dau
    , aggregator_dau + perp_dau as dau

    , lm.supply as lending_loan_capacity
    , lm.supply as lending_deposits
    , lm.borrow as lending_loans

    , tvl.lend_tvl as lending_tvl
    , tvl.perp_tvl
    , tvl.lst_tvl
    , tvl.tvl
    , oi.open_interest

    -- Fees Metrics
    , f.perp_fees
    , coalesce(f.aggregator_fees, 0) + coalesce(other_revenue.ape_revenue, 0) as aggregator_fees
    , f.dca_fees
    , f.limit_order_fees
    , other_revenue.studio_fees as launchpad_fees
    , other_revenue.staking_revenue as lst_fees

    , coalesce(f.perp_fees, 0) + coalesce(f.dca_fees, 0) + coalesce(f.limit_order_fees, 0) 
            + coalesce(f.aggregator_fees, 0) + coalesce(other_revenue.studio_fees, 0) 
            + coalesce(other_revenue.staking_revenue, 0) + coalesce(other_revenue.ape_revenue, 0) as fees
    
    , perp_supply_side_revenue as lp_fee_allocation
    
    , coalesce(f.dca_revenue, 0) + coalesce(f.aggregator_revenue, 0) 
        + coalesce(f.perp_revenue, 0) + coalesce(f.limit_order_revenue, 0) + coalesce(other_revenue.studio_revenue, 0) 
        + coalesce(other_revenue.staking_revenue, 0) + coalesce(other_revenue.ape_revenue, 0)  as treasury_fee_allocation

    , coalesce(other_revenue.referral_fees, 0) + coalesce(f.aggregator_fees, 0) - coalesce(f.aggregator_revenue, 0) as other_fee_allocation

    , coalesce(f.perp_fees, 0) + coalesce(f.dca_fees, 0) + coalesce(f.limit_order_fees, 0)
            + coalesce(f.aggregator_fees, 0) + coalesce(other_revenue.studio_fees, 0)
            + coalesce(other_revenue.staking_revenue, 0) + coalesce(other_revenue.ape_revenue, 0)
            - coalesce(perp_supply_side_revenue, 0) as gross_revenue

    -- Financial Metrics
    , buyback_daily * market_metrics.price as passive_revenue
    , buyback_daily * market_metrics.price as revenue

    , buyback_daily * market_metrics.price as buybacks
    -- Token Turnover Metrics
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv
    -- JUP Token Supply Data
    , coalesce(daily_supply_data.emissions_native, 0) as emissions_native
    , coalesce(daily_supply_data.premine_unlocks_native, 0) as premine_unlocks_native
    , coalesce(daily_supply_data.emissions_native, 0) + coalesce(daily_supply_data.premine_unlocks_native, 0) - coalesce(daily_supply_data.burns_native, 0) as net_supply_change_native

    -- Supply Data
    , supply_data.max_supply as max_supply_native
    , supply_data.total_supply as total_supply_native
    , supply_data.issued_supply as outstanding_supply_native
    , supply_data.circulating_supply as circulating_supply_native

    -- Monthly Jupiter Token Data
    , mjrd.tokenholder_value_accrual as tokenholder_value_accrual
    , mjrd.net_emissions_to_holder_revenue as net_emissions_to_holder_revenue

    -- Treasury
    , treasury_data.treasury
    , treasury_data.own_token_treasury
    , treasury_data.own_token_treasury_native
    , treasury_data.net_treasury

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join market_metrics using (date)
left join aggregator_volume_data using (date)
left join fundamentals f using (date)
left join daily_supply_data using (date)
left join tvl using (date)
left join solana_price sp using (date)
left join other_revenue using (date)
left join supply_data using (date)
left join monthly_jupiter_revenue_data mjrd using (date)
left join daily_open_interest_data oi using (date)
left join lend_metrics lm using (date)
left join treasury_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date, custom_healing_days=3) }}
and date_spine.date < to_date(sysdate())
