{{ config(
    tags=['anomaly_testing', 'volume', 'squads'],
    enabled=var('run_anomaly_testing', false),
    severity='error'
) }}

with monthly as (
    select date_trunc('month', date)::date as bucket, count(*) as cnt
    from {{ ref('fact_squads_usdc_monthly_metrics') }}
    where date >= current_date - 365
      and date < date_trunc('month', current_date)
    group by 1
),
ranked as (
    select bucket, cnt, row_number() over (order by bucket desc) as rn
    from monthly
),
latest as (select cnt as latest_cnt, bucket as latest_bucket from ranked where rn = 1),
baseline as (select median(cnt) as med from ranked where rn between 2 and 12)
select l.latest_bucket, l.latest_cnt, b.med as baseline_med
from latest l cross join baseline b
where l.latest_cnt < b.med * 0.1 and b.med > 0
