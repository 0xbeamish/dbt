{{
    config(
        materialized="incremental",
        snowflake_warehouse = 'MORPHO',
        database = 'RESULTS',
        schema = 'EZ_METRICS',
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

with morpho_lending_data as (
    select
        date
        , sum(borrow) as borrow
        , sum(supply) as supply
        , sum(supply) + sum(collateral) as deposit
        , sum(collateral) as collateral
        , sum(tvl) as tvl
        , sum(interest_fees) as interest_fees
    from {{ ref("fact_morpho_daily_metrics_by_market") }}
    group by 1
)
, morpho_dau_txns_fees as (
    SELECT
        block_timestamp::date as date,
        count(distinct usr) as dau,
        count(*) as txns
    FROM {{ ref("fact_morpho_events_agg") }}
    WHERE collateral_token <> '0xda1c2c3c8fad503662e41e324fc644dc2c5e0ccd' -- Bad token
    GROUP BY 1
)
, all_token_incentives as (
    select date, chain, amount_native, amount_usd from {{ ref('fact_morpho_base_token_incentives') }}
    union all
    select date, chain, amount_native, amount_usd from {{ ref('fact_morpho_ethereum_token_incentives') }}
)

, morpho_token_incentives as (
    select
        date
        , sum(coalesce(amount_native, 0)) as token_incentives_native
        , sum(coalesce(amount_usd, 0)) as token_incentives
    from all_token_incentives
    group by 1
)

, market_metrics as (
    {{ get_coingecko_metrics('morpho') }}
)

, morpho_supply_data as (
    select
        date
        , premine_unlocks_native
        , net_supply_change_native
        , circulating_supply_native
    from {{ ref("fact_morpho_supply_data") }}
)
, treasury_data as (
    select
        date
        , sum(case when symbol = 'morpho' then balance else 0 end) as own_token_treasury
        , sum(case when symbol = 'morpho' then balance_native else 0 end) as own_token_treasury_native
        , sum(case when symbol <> 'morpho' then balance else 0 end) as net_treasury
        , sum(balance) as treasury
    from {{ ref("fact_morpho_treasury_balances") }}
    group by 1
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'morpho_token_incentives', 
            'morpho_dau_txns_fees', 
            'morpho_supply_data', 
            'morpho_lending_data', 
            'treasury_data', 
            'market_metrics'
        ]
    ) }}
)

, monthly_data as (
    select
        date_trunc('month', date) as date,
        0 - sum(token_incentives_native) as tokenholder_value_accrual,
        0 as net_emissions_to_holder_revenue
    from date_spine as ds 
    left join morpho_token_incentives using (date)
    group by 1
)

select
    date_spine.date
    , 'morpho' as artemis_id
    
    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , morpho_dau_txns_fees.dau as lending_dau
    , morpho_dau_txns_fees.dau as dau
    , morpho_dau_txns_fees.txns as lending_txns
    , morpho_dau_txns_fees.txns as txns
    , morpho_lending_data.borrow as lending_loans
    , morpho_lending_data.supply as lending_loan_capacity
    , coalesce(morpho_lending_data.supply, 0) - coalesce(morpho_lending_data.borrow, 0) as lending_borrowing_capacity
    , morpho_lending_data.deposit as lending_deposits
    , morpho_lending_data.collateral as lending_collateral
    , morpho_lending_data.tvl
    
    -- Financial Statements (Interest goes to Liquidity Suppliers (Lenders) + Vaults Performance Fees)
    , morpho_lending_data.interest_fees as lending_interest_fees
    , morpho_lending_data.interest_fees as fees
    
    -- Financial Statements
    , 0 as revenue
    , 0 as passive_revenue
    , morpho_token_incentives.token_incentives_native
    , morpho_token_incentives.token_incentives
    , coalesce(revenue, 0) - coalesce(morpho_token_incentives.token_incentives, 0) as earnings
    
    -- Supply Data
    , morpho_supply_data.premine_unlocks_native
    , morpho_supply_data.circulating_supply_native

    -- Treasury Data
    , treasury_data.own_token_treasury
    , treasury_data.own_token_treasury_native
    , treasury_data.net_treasury
    , treasury_data.treasury

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- Monthly Data
    , monthly_data.tokenholder_value_accrual
    , monthly_data.net_emissions_to_holder_revenue

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join morpho_lending_data using (date)
left join morpho_dau_txns_fees using (date)
left join morpho_supply_data using (date)
left join morpho_token_incentives using (date)
left join market_metrics using (date)
left join monthly_data using (date)
left join treasury_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())