{{
    config(
        materialized="view",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        snowflake_warehouse="COMMON",
    )
}}

select 
    date,
    artemis_id,
    chain,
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
from {{ ref("fact_protocol_datahub_by_chain_gold") }}
where date < to_date(sysdate())
order by date desc, artemis_id asc