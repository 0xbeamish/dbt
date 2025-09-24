{{
    config(
        materialized="table",
        snowflake_warehouse="RONIN",
    )
}}

With inflows as (
    select
        date,
        revenue
    from {{ ref("fact_ronin_treasury_inflows") }}
),
burns as (
    select
        day as date,
        burned_ron
    from {{ ref("fact_ronin_burns") }}
),
date_spine as (
    select
        date
    from {{ ref("dim_date_spine") }}
    where date >= '2022-10-31' and date <= to_date(sysdate())
),
price_data as ({{ get_coingecko_metrics("ronin") }})


SELECT
    ds.date,
    COALESCE(b.burned_ron, 0)                                          AS burns_native,
    COALESCE(b.burned_ron, 0) * COALESCE(p.price, 0)                   AS burns,
    (COALESCE(b.burned_ron, 0) * COALESCE(p.price, 0)) + COALESCE(i.revenue, 0) AS revenue
FROM date_spine ds
LEFT JOIN price_data p ON p.date = ds.date
LEFT JOIN inflows i    ON i.date = ds.date
LEFT JOIN burns b      ON b.date = ds.date
ORDER BY ds.date
