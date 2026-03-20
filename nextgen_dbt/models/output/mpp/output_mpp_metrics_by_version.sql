{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="ez_mpp_metrics_by_version",
    materialized="incremental",
    unique_key=["date", "version"],
    incremental_strategy="merge",
    on_schema_change="append_new_columns",
    merge_exclude_columns=["created_on"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    database="OUTPUT",
    schema="MPP",
    group="mpp",
    tags=["ez_metrics"]
) }}

{# ez_mpp_metrics_by_version: Daily MPP charge metrics split by Real vs Gamed #}
{# version = 'Real' (fraud_flag = 0) or 'Gamed' (fraud_flag = 1) #}
{# Only applies to charges — sessions don't have fraud detection yet #}
{# Buyers excluded — fraud analysis is seller-focused (version splits charge recipients, not payers) #}

with date_spine as (
    {{ dbt_utils.date_spine(
        datepart="day",
        start_date="to_date('2026-01-01')",
        end_date="to_date(sysdate())"
    ) }}
)

, date_spine_cleaned as (
    select date_day::date as date
    from date_spine
)

, aggregated as (
    select
        block_date as date
        , fraud_flag
        , count(*) as txns
        , coalesce(sum(amount_usd), 0) as volume
    from {{ ref('transform_mpp_txns') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1, 2
)

-- Daily unique sellers per version (plain count(distinct), consistent with all other MPP models)
, daily_sellers as (
    select
        block_date as date
        , fraud_flag
        , count(distinct recipient) as sellers
    from {{ ref('transform_mpp_txns') }}
    where recipient is not null
        and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1, 2
)

-- WARNING: Scans ALL history (no date filter) for first-appearance tracking. Required for correctness.
, cumulative_sellers as (
    select
        date, fraud_flag
        , sum(new_sellers) over (partition by fraud_flag order by date rows between unbounded preceding and current row) as cumulative_sellers
    from (
        select date, fraud_flag, count(*) as new_sellers
        from (
            select block_date as date, fraud_flag, recipient as seller
                , row_number() over (partition by fraud_flag, recipient order by block_date) as rn
            from {{ ref('transform_mpp_txns') }}
            where recipient is not null
        )
        where rn = 1
        group by date, fraud_flag
    )
)

, all_versions as (
    select fraud_flag, min(date) as first_date
    from aggregated
    group by 1
)

, date_version_spine as (
    select date_spine_cleaned.date, all_versions.fraud_flag
    from date_spine_cleaned
    cross join all_versions
    where date_spine_cleaned.date >= all_versions.first_date
)

select
    dvs.date
    , case
        when dvs.fraud_flag = 1 then 'Gamed'
        when dvs.fraud_flag = 0 then 'Real'
        else 'Unknown'
      end as version
    , coalesce(agg.txns, 0) as txns
    , coalesce(agg.volume, 0) as volume
    , case when coalesce(agg.txns, 0) > 0 then coalesce(agg.volume, 0) / agg.txns else 0 end as avg_txn_size
    , coalesce(ds.sellers, 0) as sellers
    , coalesce(
        csv.cumulative_sellers,
        lag(csv.cumulative_sellers) ignore nulls over (partition by dvs.fraud_flag order by dvs.date),
        0
      ) as cumulative_sellers
    , sysdate() as created_on
    , sysdate() as modified_on
from date_version_spine dvs
left join aggregated agg on dvs.date = agg.date and dvs.fraud_flag = agg.fraud_flag
left join daily_sellers ds on dvs.date = ds.date and dvs.fraud_flag = ds.fraud_flag
left join cumulative_sellers csv on dvs.date = csv.date and dvs.fraud_flag = csv.fraud_flag
where dvs.date < to_date(sysdate())
    and dvs.date >= '2026-03-18'
    and {{ build_date_cte_filter(date_column='dvs.date', lookback_days=lookback_days) }}
