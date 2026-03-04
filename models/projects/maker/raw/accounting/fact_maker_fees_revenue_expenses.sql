{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_maker_fees_revenue_expenses"
    )
}}


select
    date(period) as date,
    sum(case
            when
                account_id like '311%' AND account_id NOT IN ('31172', '31173', '31180') and sum_value >= 0 -- Stability fees
            then sum_value
        end
    ) as stability_fees,
    sum(case
            when account_id like '313%' and sum_value >= 0 -- Trading fees
            then sum_value
        end
    ) as trading_fees,
    sum(case
            when
                account_id like '311%' AND account_id NOT IN ('31172', '31173', '31180') -- Stability fees
                or account_id like '313%' -- Trading fees
            then 
                case when sum_value >= 0 then sum_value else 0 end
        end
    ) as fees,
    sum(
        case
            when account_id like '311%'  -- Gross Interest Revenues
            then 
                case when sum_value >= 0 then sum_value else 0 end
        end
    ) as primary_revenue,
    sum(
        case
            when account_id like '312%'  -- Liquidation Revenues
                or account_id like '313%'  -- Trading Revenues
            then sum_value
        end
    ) as other_revenue,
    sum(
        case
            when account_id like '312%'  -- Liquidation Revenues
            then sum_value
        end
    ) as liquidation_revenue,
    sum(
        case
            when account_id like '313%'  -- Trading Revenues
            then sum_value
        end
    ) as trading_revenue,
    sum(
        case
            when account_id like '312%'  -- Liquidation Revenues
                or account_id like '313%'  -- Trading Revenues
                or account_id like '311%'  -- Gross Interest Revenues
            then
                case when sum_value >= 0 then sum_value else 0 end
        end
    ) as protocol_revenue,
    sum(
        case
            when account_id = '31410' and sum_value < 6e7 -- MKR Mints (filter out large 60m transfer)
            then sum_value
        end
    ) as token_incentives,
    sum(
        case
            when account_id like '316%' and account_id <> '31640'  -- Direct Expenses (excl. Sky Staking Rewards, tracked via fact_maker_sky_token_incentives)
            then -sum_value
        end
    ) as direct_expenses,
    sum(
        case
            when (account_id like '317%'  -- Indirect Expenses
                or account_id like '321%'  -- MKR Token Expenses
                or account_id like '331%'  -- DS Pause Proxy
            ) and sum_value < 5e7
            then -sum_value
        end
    ) as operating_expenses,
    -- total_expenses includes:
    --   316%: Direct Expenses (DSR/SSR interest paid to savers, liquidation costs)
    --         Excludes 31640 (Sky Staking Rewards) — tracked via fact_maker_sky_token_incentives
    --   317%: Indirect Expenses (core unit/workforce compensation, the largest category)
    --   321%: MKR Token Expenses (MKR pause proxy transactions)
    --   331%: DS Pause Proxy (treasury flows, vest creates/yanks)
    --   31410: MKR Mints (token incentive minting events)
    -- Note: ez_maker_metrics adds Sky token incentives on top of total_expenses
    sum(
        case
            when ((account_id like '316%' and account_id <> '31640')  -- Direct Expenses (excl. Sky Staking Rewards)
                or account_id like '317%'  -- Indirect Expenses
                or account_id like '321%'  -- MKR Token Expenses
                or account_id like '331%'  -- DS Pause Proxy
                or account_id = '31410')
                and sum_value < 5e7
            then -sum_value
        end
    ) as total_expenses
from  {{ ref('fact_accounting_agg') }}
group by 1