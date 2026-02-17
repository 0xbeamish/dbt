{{
    config(
        materialized="table",
        database="GOLD",
        schema="SCREENER",
        snowflake_warehouse="COMMON",
        cluster_by=["asset_type", "metric_date"],
        tags=["nextgen_screener"]
    )
}}

with protocol_data as (
    select
        artemis_id,
        date,
        revenue,
        market_cap,
        price,
        fdmc
    from {{ source('LEGACY_PROD', 'fact_protocol_datahub_gold') }}
    where revenue is not null
)
, latest_dates as (
    select
        artemis_id,
        max(date) as latest_date
    from protocol_data
    group by artemis_id
    having max(date) >= dateadd(day, -90, current_date())
)
, current_ltm as (
    select
        pd.artemis_id,
        ld.latest_date as metric_date,
        sum(pd.revenue) as ltm_revenue,
        count(distinct pd.date) as days_count
    from protocol_data pd
    inner join latest_dates ld on pd.artemis_id = ld.artemis_id
    where pd.date > dateadd(day, -365, ld.latest_date)
        and pd.date <= ld.latest_date
    group by pd.artemis_id, ld.latest_date
    having count(distinct pd.date) >= 350
)
, prior_ltm as (
    select
        pd.artemis_id,
        sum(pd.revenue) as prior_ltm_revenue,
        count(distinct pd.date) as prior_days_count
    from protocol_data pd
    inner join latest_dates ld on pd.artemis_id = ld.artemis_id
    where pd.date > dateadd(day, -730, ld.latest_date)
        and pd.date <= dateadd(day, -365, ld.latest_date)
    group by pd.artemis_id
    having count(distinct pd.date) >= 350
)
, final as (
    select
        c.artemis_id,
        c.ltm_revenue,
        c.metric_date,
        case
            when p.prior_ltm_revenue is not null and p.prior_ltm_revenue != 0
            then (c.ltm_revenue - p.prior_ltm_revenue) / abs(p.prior_ltm_revenue)
            else null
        end as rev_growth_yoy_pct
    from current_ltm c
    left join prior_ltm p on c.artemis_id = p.artemis_id
)

select
    'token-' || f.artemis_id as asset_id,
    f.artemis_id,
    null as ticker,
    coalesce(p.coingecko_id, f.artemis_id) as coingecko_id,
    coalesce(p.protocol_name, f.artemis_id) as name,
    'token' as asset_type,

    -- LTM metrics (fundamental data)
    f.ltm_revenue,
    null::float as ltm_ebitda,
    null::float as ltm_net_income,
    null::float as ltm_gross_profit,

    -- Annualized metrics (not applicable for tokens)
    null::float as annualized_revenue,
    null::float as annualized_ebitda,
    null::float as annualized_net_income,
    null::float as annualized_gross_profit,

    -- YoY Growth metrics
    f.rev_growth_yoy_pct as ltm_revenue_growth_yoy_pct,
    null::float as ltm_ebitda_growth_yoy_pct,
    null::float as ltm_net_income_growth_yoy_pct,
    null::float as ltm_gross_profit_growth_yoy_pct,

    -- Annualized revenue growth (not applicable for tokens)
    null::float as annualized_revenue_growth,

    -- Latest quarter margin metrics (not applicable for tokens)
    null::float as ebitda_pct,
    null::float as net_income_pct,

    -- Balance sheet data (not applicable for tokens)
    null::float as shares_outstanding,
    null::float as total_debt,
    null::float as cash,

    f.metric_date
from final f
left join {{ ref('gold_protocols') }} p
    on f.artemis_id = p.protocol_code
    and p.is_current = true
