{{
    config(
        materialized="view",
        database="RESULTS",
        schema="EZ_METRICS",
        snowflake_warehouse="COMMON",
    )
}}

select 
    date,
    artemis_id,
    sectors,
    dau,
    txns,
    spot_volume,
    perp_volume,
    aggregator_volume,
    fees,
    revenue,
    tvl,
    lending_loans,
    lending_deposits,
    price,
    market_cap,
    fdmc,
    token_volume
from {{ ref("fact_protocol_datahub_gold") }}
where date < to_date(sysdate())
order by date desc, artemis_id asc