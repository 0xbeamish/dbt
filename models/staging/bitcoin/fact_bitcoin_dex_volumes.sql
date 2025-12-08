with
    bisq as (
        with max_extraction as (
            select max(extraction_date) as max_date
            from {{ source('PROD_LANDING', 'raw_bisq_daily_volume') }}
        )
        select
            DATE_TRUNC('DAY', value:date::date) as date,
            value:volume_btc::float as bisq_volume_btc
        from
            {{ source('PROD_LANDING', 'raw_bisq_daily_volume') }},
            lateral flatten(input => parse_json(source_json))
        where extraction_date = (select max_date from max_extraction)
    ),
    lnexchange as (
        with max_extraction as (
            select max(extraction_date) as max_date
            from {{ source('PROD_LANDING', 'raw_lnexchange_daily_volume') }}
        )
        select
            DATE_TRUNC('DAY', value:date::date) as date,
            value:volume_usd::number as lnexchange_volume
        from
            {{ source('PROD_LANDING', 'raw_lnexchange_daily_volume') }},
            lateral flatten(input => parse_json(source_json))
        where extraction_date = (select max_date from max_extraction)
    ), prices AS(
        SELECT
            DATE_TRUNC('DAY', timestamp)::DATE AS date,
            AVG(price) AS price
        FROM {{source('DUNE_PRICES', 'hour')}}
        WHERE
            blockchain = 'bitcoin' AND symbol = 'BTC'
        GROUP BY 1
    )
select
    coalesce(bisq.date, lnexchange.date) as date,
    sum((coalesce(bisq.bisq_volume_btc, 0) * prices.price) + coalesce(lnexchange_volume, 0)) as volume_usd
from bisq
full join lnexchange on bisq.date = lnexchange.date
left join prices prices
    on bisq.date = prices.date
group by 1
order by date desc
