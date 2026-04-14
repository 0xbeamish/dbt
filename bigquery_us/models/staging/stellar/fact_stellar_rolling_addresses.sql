{{ config(materialized="incremental", unique_key="date", tags=["bitcoin-data"]) }}

{% set max_date = get_max_timestamp(this, "date") %}

with
    distinct_dates as (
        select distinct date(date_trunc(closed_at, day)) as raw_date
        from {{ source("CRYPTO_STELLAR", "enriched_history_operations") }}
        where
            successful = true
        {% if is_incremental() %}
                AND date(date_trunc(closed_at, day))
                >= date_sub(date('{{ max_date }}'), interval 1 day)
        {% endif %}
    ),
    distinct_dates_for_rolling_active_address as (
        select distinct
            date(date_trunc(closed_at, day)) as raw_date, IF(type = 0, account, op_source_account) as from_address
        from {{ source("CRYPTO_STELLAR", "enriched_history_operations") }}
        where
            successful = true
        {% if is_incremental() %}
                AND date(date_trunc(closed_at, day))
                >= date_sub(date('{{ max_date }}'), interval 30 day)
        {% endif %}
    ),
    rolling_mau as (
        select t1.raw_date, count(distinct t2.from_address) as mau
        from distinct_dates t1
        join
            distinct_dates_for_rolling_active_address t2
            on t2.raw_date
            between date_sub(t1.raw_date, interval 29 day) and t1.raw_date
        group by t1.raw_date
    ),
    rolling_wau as (
        select t1.raw_date, count(distinct t2.from_address) as wau
        from distinct_dates t1
        join
            distinct_dates_for_rolling_active_address t2
            on t2.raw_date between date_sub(t1.raw_date, interval 6 day) and t1.raw_date
        group by t1.raw_date
    )
select rolling_mau.raw_date as date, 'stellar' as chain, mau, wau
from rolling_mau
left join rolling_wau using (raw_date)
where rolling_mau.raw_date < current_date()
order by date
