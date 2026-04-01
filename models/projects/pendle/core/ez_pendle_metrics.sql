{{
    config(
        materialized="incremental",
        snowflake_warehouse="PENDLE",
        database="pendle",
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
    swap_fees as (
        SELECT
            date
            , SUM(fees) as swap_fees
            , SUM(supply_side_fees) as supply_side_fees
            , SUM(revenue) as swap_revenue
            , SUM(volume) as swap_volume
        FROM
        {{ ref('fact_pendle_trades') }}
        GROUP BY 1
    )
    , yield_fees as (
        SELECT
            date
            , SUM(fees) as yield_revenue
        FROM
            {{ ref('fact_pendle_yield_fees') }}
        GROUP BY 1
    )
    , other_fees as (
        SELECT
            date
            , SUM(fees) as other_fees
        FROM
            {{ ref('fact_pendle_other_fees') }}
        GROUP BY 1
    )
    , daus_txns as (
        SELECT
            date
            , SUM(daus) as daus
            , SUM(daily_txns) as daily_txns
        FROM
            {{ ref('fact_pendle_daus_txns') }}
        GROUP BY 1
    )
    , token_incentives_cte as (
        SELECT
            date
            , SUM(token_incentives) as token_incentives
            , SUM(token_incentives_native) as token_incentives_native
        FROM
            {{ref('fact_pendle_token_incentives_by_chain')}}
        GROUP BY 1
    )
    , tvl as (
        WITH aggregated_tvl as (
            SELECT
                date
                , SUM(tvl_usd) as tvl
                , SUM(tvl_usd) as net_deposits
            FROM
                {{ref('fact_pendle_tvl_by_token_and_chain')}}
            GROUP BY 1
        )
        SELECT 
            date 
            , tvl
            , net_deposits
            , {{ daily_pct_change('tvl') }} as tvl_pct_change
        FROM aggregated_tvl
    )
    , treasury_value_cte as (
        select
            date,
            sum(balance) as treasury_value
        from {{ref('fact_pendle_treasury')}}
        group by 1
    )
    , treasury_value_native_cte as (
        select
            date,
            sum(balance_native) as treasury_value_native,
            sum(balance) as native_treasury_value
        from {{ref('fact_pendle_treasury')}}
        where token = 'PENDLE'
        group by 1
    )
    , price_data_cte as(
        {{ get_coingecko_metrics('pendle') }}
    )
    , tokenholder_count as (
        select * 
        from {{ref('fact_pendle_token_holders')}}
    )
    , supply_data as (
        SELECT
            date,
            emissions_native,
            unlocks_native,
            pendle_locked,
            total_supply_native,
            issued_supply_native,
            circulating_supply_native
        FROM {{ ref('fact_pendle_supply_data')}}
    )
    , ybs_in_pendle as (
        select
            date,
            sum(tvl_usd / nullif(total_ybs_supply,0)) as percent_ybs_in_pendle
        from {{ref('fact_pendle_tvl_by_token_and_chain')}}
        left join {{ ref('fact_total_ybs_mcap')}} using(date)
            where symbol in ('USR', 'FRAX', 'DAI', 'SDAI')
            or symbol ilike '%USD%'
        GROUP BY 1
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'swap_fees',
                'yield_fees',
                'other_fees',
                'daus_txns',
                'token_incentives_cte',
                'tvl',
                'treasury_value_cte',
                'treasury_value_native_cte',
                'price_data_cte',
                'tokenholder_count',
                'supply_data',
                'ybs_in_pendle'
            ]
        ) }}
    )
SELECT
    date_spine.date
    , 'pendle' as artemis_id

    -- Standardized Metrics

    -- Market Metrics
    , p.price
    , p.fdmc
    , p.market_cap
    , p.token_volume

    --Usage Metrics
    , d.daus as spot_dau
    , d.daus as dau
    , d.daily_txns as spot_txns
    , d.daily_txns as txns
    , f.swap_volume as spot_volume
    , t.tvl as tvl
    , t.tvl_pct_change

    -- Fee Metrics
    , coalesce(yf.yield_revenue, 0) as yield_fees
    , coalesce(f.swap_fees, 0) as spot_fees
    , coalesce(other_fees.other_fees, 0) as other_fees
    , coalesce(f.swap_fees, 0) + coalesce(yf.yield_revenue, 0) + coalesce(other_fees.other_fees, 0) as fees
    , coalesce(f.swap_revenue, 0) + coalesce(yf.yield_revenue, 0) + coalesce(other_fees.other_fees, 0) as staking_fee_allocation
    , f.supply_side_fees as lp_fee_allocation

    -- Financial Statement Metrics
    , CASE 
        WHEN p.date < '2025-09-01'
            THEN coalesce(f.swap_revenue, 0) + coalesce(yf.yield_revenue, 0) + coalesce(other_fees.other_fees, 0)
            ELSE (coalesce(f.swap_revenue, 0) + coalesce(yf.yield_revenue, 0) + coalesce(other_fees.other_fees, 0)) * 0.8 -- As of 2025-09-01, 20% of these fees are sent to a multisig "treasury" for ops (docs + confirmed with the team)
        END as revenue
    , CASE 
        WHEN p.date < '2025-09-01'
            THEN coalesce(f.swap_revenue, 0) + coalesce(yf.yield_revenue, 0) + coalesce(other_fees.other_fees, 0)
            ELSE (coalesce(f.swap_revenue,0) + coalesce(yf.yield_revenue,0) + coalesce(other_fees.other_fees, 0)) * 0.8 -- As of 2025-09-01, 20% of these fees are sent to a multisig "treasury" for ops (docs + confirmed with the team)
        END as active_revenue -- Fees to vePENDLE
    , 0 as passive_revenue -- Keeping for old revenue metric continuity
    , coalesce(ti.token_incentives, 0) as token_incentives
    , revenue - token_incentives as earnings

    -- Treasury Metrics
    , tv.treasury_value as treasury
    , tn.native_treasury_value as own_token_treasury
    , tn.treasury_value_native as own_token_treasury_native

    -- Supply Metrics
    , emissions_native
    , unlocks_native as premine_unlocks_native
    , pendle_locked as locked_supply_native
    , total_supply_native
    , issued_supply_native as outstanding_supply_native
    , circulating_supply_native

    -- Other Metrics
    , coalesce(ti.token_incentives, 0) as gross_emissions
    , coalesce(ti.token_incentives_native, 0) as gross_emissions_native

    , p.token_turnover_fdv
    , p.token_turnover_circulating
    , tc.token_holder_count

    -- Bespoke Metrics
    , percent_ybs_in_pendle

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on

FROM date_spine
LEFT JOIN price_data_cte p using (date)
LEFT JOIN swap_fees f using (date)
LEFT JOIN yield_fees yf using (date)
LEFT JOIN daus_txns d using (date)
LEFT JOIN token_incentives_cte ti using (date)
LEFT JOIN tvl t using (date)
LEFT JOIN treasury_value_cte tv using (date)
LEFT JOIN treasury_value_native_cte tn using (date)
LEFT JOIN tokenholder_count tc using (date)
LEFT JOIN supply_data sd using (date)
LEFT JOIN ybs_in_pendle yb using (date)
LEFT JOIN other_fees using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
