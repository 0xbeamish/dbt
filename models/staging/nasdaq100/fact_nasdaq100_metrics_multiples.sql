{{
    config(
        materialized="table",
        snowflake_warehouse='NASDAQ100'
    )
}}

with raw_data as (
    select
        date as date_raw
        , market_cap
        , enterprise_value
        , pe_ratio
        , forward_pe_ratio
        , peg_ratio
        , ps_ratio
        , pb_ratio
        , ev_to_revenue
        , ev_to_ebitda
    from {{ ref('nasdaq100_multiples') }}
)

, parsed_dates as (
    select
        case 
            when date_raw = 'ttm' then to_date(sysdate())
            else to_date(date_raw, 'MM/DD/YY')
        end as period_date
        , market_cap
        , enterprise_value
        , pe_ratio
        , forward_pe_ratio
        , peg_ratio
        , ps_ratio
        , pb_ratio
        , ev_to_revenue
        , ev_to_ebitda
    from raw_data
)

-- Create full date spine: every single day from earliest period to today
, date_spine as (
    select date
    from {{ ref('dim_date_spine') }}
    where date >= (select min(period_date) from parsed_dates)
      and date <= to_date(sysdate())
)

, data_with_gaps as (
    select
        ds.date
        , pd.period_date
        , pd.market_cap
        , pd.enterprise_value
        , pd.pe_ratio
        , pd.forward_pe_ratio
        , pd.peg_ratio
        , pd.ps_ratio
        , pd.pb_ratio
        , pd.ev_to_revenue
        , pd.ev_to_ebitda
    from date_spine ds
    left join parsed_dates pd on ds.date = pd.period_date
)

-- Get the latest and second latest dates
, date_ranks as (
    select 
        period_date,
        row_number() over (order by period_date desc) as rn
    from parsed_dates
    where period_date is not null
)

, latest_dates as (
    select
        max(case when rn = 1 then period_date end) as latest_date,
        max(case when rn = 2 then period_date end) as second_latest_date
    from date_ranks
)

-- Backward fill: each date gets value from the most recent past period
, backward_filled as (
    select
        date
        , last_value(period_date) ignore nulls over (order by date rows between unbounded preceding and current row) as source_period_date
        , last_value(market_cap) ignore nulls over (order by date rows between unbounded preceding and current row) as market_cap
        , last_value(enterprise_value) ignore nulls over (order by date rows between unbounded preceding and current row) as enterprise_value
        , last_value(pe_ratio) ignore nulls over (order by date rows between unbounded preceding and current row) as pe_ratio
        , last_value(forward_pe_ratio) ignore nulls over (order by date rows between unbounded preceding and current row) as forward_pe_ratio
        , last_value(peg_ratio) ignore nulls over (order by date rows between unbounded preceding and current row) as peg_ratio
        , last_value(ps_ratio) ignore nulls over (order by date rows between unbounded preceding and current row) as ps_ratio
        , last_value(pb_ratio) ignore nulls over (order by date rows between unbounded preceding and current row) as pb_ratio
        , last_value(ev_to_revenue) ignore nulls over (order by date rows between unbounded preceding and current row) as ev_to_revenue
        , last_value(ev_to_ebitda) ignore nulls over (order by date rows between unbounded preceding and current row) as ev_to_ebitda
    from data_with_gaps
)

-- Get latest period data to backfill to second latest date
, latest_period_data as (
    select
        market_cap
        , enterprise_value
        , pe_ratio
        , forward_pe_ratio
        , peg_ratio
        , ps_ratio
        , pb_ratio
        , ev_to_revenue
        , ev_to_ebitda
    from parsed_dates
    cross join latest_dates
    where period_date = latest_date
)

-- Final: override dates > second latest with ttm data, everything else uses backward fill
, final_data as (
    select
        bf.date
        , case 
            when bf.date > ld.second_latest_date then ld.latest_date
            else bf.source_period_date
          end as source_period_date
        , case 
            when bf.date > ld.second_latest_date then lpd.market_cap
            else bf.market_cap
          end as market_cap
        , case 
            when bf.date > ld.second_latest_date then lpd.enterprise_value
            else bf.enterprise_value
          end as enterprise_value
        , case 
            when bf.date > ld.second_latest_date then lpd.pe_ratio
            else bf.pe_ratio
          end as pe_ratio
        , case 
            when bf.date > ld.second_latest_date then lpd.forward_pe_ratio
            else bf.forward_pe_ratio
          end as forward_pe_ratio
        , case 
            when bf.date > ld.second_latest_date then lpd.peg_ratio
            else bf.peg_ratio
          end as peg_ratio
        , case 
            when bf.date > ld.second_latest_date then lpd.ps_ratio
            else bf.ps_ratio
          end as ps_ratio
        , case 
            when bf.date > ld.second_latest_date then lpd.pb_ratio
            else bf.pb_ratio
          end as pb_ratio
        , case 
            when bf.date > ld.second_latest_date then lpd.ev_to_revenue
            else bf.ev_to_revenue
          end as ev_to_revenue
        , case 
            when bf.date > ld.second_latest_date then lpd.ev_to_ebitda
            else bf.ev_to_ebitda
          end as ev_to_ebitda
    from backward_filled bf
    cross join latest_dates ld
    cross join latest_period_data lpd
    where bf.market_cap is not null  -- Ensure we have data
)

select
    date
    , source_period_date
    , market_cap
    , enterprise_value
    , pe_ratio
    , forward_pe_ratio
    , peg_ratio
    , ps_ratio
    , pb_ratio
    , ev_to_revenue
    , ev_to_ebitda
from final_data
order by date desc
