{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="core",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias="ez_metrics_by_token"
    )
}}

WITH
    fees_revenue_expenses AS (
        SELECT
            date,
            token,
            stability_fees,
            trading_fees,
            fees,
            primary_revenue,
            liquidation_revenue,
            other_revenue,
            protocol_revenue,
            token_incentives,
            direct_expenses,
            operating_expenses,
            total_expenses
        FROM {{ ref('fact_maker_fees_revenue_expenses_by_token') }}
    )
    , treasury AS (
            SELECT
                date,
                token,
                surplus as treasury
            FROM
                {{ ref('fact_system_surplus_dai') }}
            UNION ALL
            SELECT
                date,
                token,
                sum(amount_native) as treasury
            FROM
                {{ ref('fact_treasury_mkr') }}
            group by 1,2
            UNION ALL
            SELECT
                date,
                token,
                amount_native as treasury
            FROM
                {{ ref('fact_treasury_lp_balances') }}
    )
    , treasury_native AS (
        SELECT date, token, sum(amount_native) as treasury_native FROM {{ ref('fact_treasury_mkr') }} group by 1,2
    )
    , net_treasury AS (
            SELECT
                date,
                'DAI' as token,
                surplus as net_treasury
            FROM
                {{ ref('fact_system_surplus_dai') }}
            UNION ALL
            SELECT
                date,
                token,
                amount_native as net_treasury
            FROM
                {{ ref('fact_treasury_lp_balances') }}
    )
    , tvl_metrics AS (
        -- USD-denominated. Excludes Maker/Sky governance + reward tokens that sit in
        -- lending-pool-tagged addresses (treasury holdings, not borrow-side collateral).
        -- Note: this filter is by-token only; the agg-grain ez_maker_metrics still sums
        -- all balances, so by-token sum will be ~10-12% lower than agg tvl.
        SELECT
            date,
            symbol as token,
            sum(balance) as tvl
        FROM {{ ref('fact_maker_tvl_by_address_balance') }}
        WHERE upper(symbol) NOT IN ('SKY', 'SPK', 'MKR')
        GROUP BY 1,2
    )
    , outstanding_supply AS (
        SELECT date, 'DAI' as token, outstanding_supply FROM {{ ref('fact_dai_supply') }}
    )
    , maker_sky_buybacks as (
        SELECT
            date
            , 'SKY' as token
            , amount_native as buybacks_native
            , amount as buybacks
        FROM {{ ref('fact_maker_sky_buybacks') }}
    )
    , sky_token_incentives_native as (
        SELECT
            date
            , 'SKY' as token
            , sum(token_incentives_native) as token_incentives_native
        FROM {{ ref('fact_maker_sky_token_incentives') }}
        GROUP BY 1, 2
    )

    , date_spine AS (
        {{ custom_date_spine(
            ctes_list=[
                'fees_revenue_expenses',
                'treasury',
                'tvl_metrics',
                'outstanding_supply',
                'maker_sky_buybacks',
                'sky_token_incentives_native'
            ],
            column_name='token'
        ) }}
    )

select
    date_spine.date
    , 'maker' as artemis_id
    , upper(date_spine.token) as token

    -- Standardized metrics

    -- Usage Metrics
    , COALESCE(tvl_metrics.tvl, 0) AS tvl
    , COALESCE(tvl_metrics.tvl, 0) AS lending_deposits
    , COALESCE(outstanding_supply.outstanding_supply, 0) AS lending_loans

    -- Fees Metrics
    , COALESCE(fees_revenue_expenses.stability_fees,0) as stability_fees
    , COALESCE(fees_revenue_expenses.trading_fees, 0) AS trading_fees
    , COALESCE(fees_revenue_expenses.fees, 0) AS fees
    , COALESCE(fees_revenue_expenses.protocol_revenue, 0) AS treasury_fee_allocation 

    -- Financial Metrics
    , COALESCE(fees_revenue_expenses.protocol_revenue, 0) AS revenue
    , COALESCE(fees_revenue_expenses.token_incentives, 0) + COALESCE(sky_token_incentives_native.token_incentives_native, 0) AS token_incentives
    , COALESCE(sky_token_incentives_native.token_incentives_native, 0) AS token_incentives_native
    , COALESCE(fees_revenue_expenses.operating_expenses, 0) AS operating_expenses
    , COALESCE(fees_revenue_expenses.direct_expenses, 0) AS direct_expenses
    , COALESCE(fees_revenue_expenses.total_expenses, 0) AS total_expenses
    , COALESCE(fees_revenue_expenses.protocol_revenue - fees_revenue_expenses.total_expenses, 0) AS earnings

    -- Buybacks (protocol-level, only for SKY token)
    , maker_sky_buybacks.buybacks_native
    , maker_sky_buybacks.buybacks

    -- Treasury Metrics
    , COALESCE(treasury.treasury, 0) AS treasury
    , COALESCE(treasury_native.treasury_native, 0) AS own_token_treasury_native
from date_spine
left join fees_revenue_expenses
    on date_spine.date = fees_revenue_expenses.date
    and date_spine.token = fees_revenue_expenses.token
left join treasury
    on date_spine.date = treasury.date
    and date_spine.token = treasury.token
left join treasury_native
    on date_spine.date = treasury_native.date
    and date_spine.token = treasury_native.token
left join net_treasury
    on date_spine.date = net_treasury.date
    and date_spine.token = net_treasury.token
left join tvl_metrics
    on date_spine.date = tvl_metrics.date
    and date_spine.token = tvl_metrics.token
left join outstanding_supply
    on date_spine.date = outstanding_supply.date
    and date_spine.token = outstanding_supply.token
left join maker_sky_buybacks
    on date_spine.date = maker_sky_buybacks.date
    and date_spine.token = maker_sky_buybacks.token
left join sky_token_incentives_native
    on date_spine.date = sky_token_incentives_native.date
    and date_spine.token = sky_token_incentives_native.token
where {{ filter_null_metrics(['fees_revenue_expenses', 'treasury', 'treasury_native', 'net_treasury', 'tvl_metrics', 'outstanding_supply', 'maker_sky_buybacks', 'sky_token_incentives_native']) }}