{{
    config(
        materialized="table",
        snowflake_warehouse="PERPETUAL_PROTOCOL",
        database="perpetual_protocol",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}


with
    trading_volume_data as (
        select date, trading_volume, chain
        from {{ ref("fact_perpetual_protocol_trading_volume") }}
        where chain is not null
    ),
    unique_traders_data as (
        select date, unique_traders, chain
        from {{ ref("fact_perpetual_protocol_unique_traders") }}
        where chain is not null
    ),
    fees_data as (
        select date, fees, chain
        from {{ ref("fact_perpetual_protocol_fees") }}
        where chain is not null
    ),
    tvl_data as (
        select date, tvl, chain
        from {{ ref("fact_perpetual_protocol_tvl") }}
        where chain is not null
    ), 
    token_incentives as (
        select
            date,
            chain,
            SUM(total_token_incentives) as token_incentives
        from {{ref('fact_perpetual_token_incentives')}}
        group by date, chain
    ),
    all_date_chain_combinations as (
        select distinct date, chain from trading_volume_data
        union
        select distinct date, chain from unique_traders_data  
        union
        select distinct date, chain from fees_data
        union
        select distinct date, chain from tvl_data
        union
        select distinct date, chain from token_incentives
    )
    , active_revenue as (
        select
            date,
            'optimism' as chain,
            sum(active_revenue) as active_revenue
        from {{ ref("fact_perpetual_protocol_veperp_fee_distributions") }}
        group by date
    )
    , date_chain_spine as (
        SELECT
            date,
            chain
        FROM {{ ref("dim_date_spine") }}
        CROSS JOIN (SELECT DISTINCT chain FROM all_date_chain_combinations)
        WHERE date >= (SELECT MIN(date) FROM trading_volume_data)
        AND date < to_date(sysdate())
    )

select
    dcs.date as date
    , 'perpetual-protocol' as artemis_id
    , dcs.chain
    
    -- Standardized Metrics
    -- Usage Metrics
    , tvd.trading_volume as perp_volume
    , utd.unique_traders as perp_dau
    , tvl_data.tvl as tvl
    , (coalesce(tvl_data.tvl, 0) - LAG(coalesce(tvl_data.tvl, 0)) OVER (PARTITION BY dcs.chain ORDER BY dcs.date)) / NULLIF(LAG(coalesce(tvl_data.tvl, 0)) OVER (PARTITION BY dcs.chain ORDER BY dcs.date), 0) * 100 as tvl_pct_change
    
    -- Fees Metrics
    , fd.fees as perp_fees
    , fd.fees as fees
    , fd.fees * 0.2 * 0.8 as staking_fee_allocation
    , fd.fees * 0.8 as lp_fee_allocation
    , fd.fees * 0.2 * 0.2 as treasury_fee_allocation
    
    -- Financial Metrics
    , fd.fees * 0.2 as revenue -- https://support.perp.com/general/legacy-reward-programs#how-it-works search '20%'
    , fd.fees * 0.2 as passive_revenue -- https://support.perp.com/general/legacy-reward-programs#how-it-works search '20%'
    , ar.active_revenue as active_revenue
    , ti.token_incentives as token_incentives
    , coalesce(fd.fees, 0) - coalesce(ti.token_incentives, 0) as earnings
from date_chain_spine dcs
left join trading_volume_data tvd using (date, chain)
left join active_revenue ar using (date, chain)
left join unique_traders_data utd using (date, chain)
left join fees_data fd using (date, chain)
left join tvl_data tvl_data using (date, chain)
left join token_incentives ti using (date, chain)
