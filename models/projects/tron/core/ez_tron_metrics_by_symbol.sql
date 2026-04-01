{{
    config(
        materialized="table",
        unique_key=["date", "symbol"],
        database="tron",
        schema="core",
        alias="ez_metrics_by_symbol",
        snowflake_warehouse="STABLECOIN_V2_LG_2",
        tags=["ai_agent_enabled", "production"]
    )
}}

with stablecoin_metrics_by_currency as (
    {{stablecoin_metrics_by_currency("tron")}}
)
, tron_usdt_transfer_statistics as (
    select
        block_timestamp::date as date,
        CASE 
            WHEN contract_address = 'TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t' THEN 'USDT'
            WHEN contract_address = 'TKHuVq1oKVruCGLvqVexFs6dawKv6fQgFs' THEN 'USDT'
            WHEN contract_address = 'TThzxNRLrW2Brp9DcTQU8i4Wd9udCWEdZ3' THEN 'USDT'
            WHEN contract_address = 'TXDk8mbtRbXeYuMNS83CfKPaYYT8XWv9Hz' THEN 'USDD'
            WHEN contract_address = 'TUpMhErZL2fhh4sVNULAbNKLokS4GjC1F4' THEN 'TUSD'
            WHEN contract_address = 'TPFqcBAaaUMCSVRCqPaQ9QnzKhmuoLR6Rc' THEN 'USD1'
            WHEN contract_address = 'TEkxiTehnzSmSe2XqrBj4w32RUN966rdz8' THEN 'USDC'
        END as symbol,
        avg(amount_native) as average_daily_transfer_value,
        median(amount_native) as median_daily_transfer_value,
        percentile_cont(0.75) within group (order by amount_native) as p75_transfer_value,
        percentile_cont(0.90) within group (order by amount_native) as p90_transfer_value,
        percentile_cont(0.95) within group (order by amount_native) as p95_transfer_value,
    from {{ref("fact_tron_token_transfers")}}
    where contract_address in ('TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t', 'TKHuVq1oKVruCGLvqVexFs6dawKv6fQgFs', 'TThzxNRLrW2Brp9DcTQU8i4Wd9udCWEdZ3'
        , 'TXDk8mbtRbXeYuMNS83CfKPaYYT8XWv9Hz', 'TUpMhErZL2fhh4sVNULAbNKLokS4GjC1F4', 'TPFqcBAaaUMCSVRCqPaQ9QnzKhmuoLR6Rc', 'TEkxiTehnzSmSe2XqrBj4w32RUN966rdz8'
    )  --USDT transfers  top row, then USDD, TUSD, USD1, USDC
    group by 1, 2
    order by 1 desc
) 

select 
    s.*,
    t.average_daily_transfer_value,
    t.median_daily_transfer_value,
    t.p75_transfer_value,
    t.p90_transfer_value,
    t.p95_transfer_value
from stablecoin_metrics_by_currency s
left join tron_usdt_transfer_statistics t using(date, symbol)
