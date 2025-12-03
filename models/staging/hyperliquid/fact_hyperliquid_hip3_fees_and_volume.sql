{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
    )
}}

-- Only looking at ventuals, xyz and felix for now
select 
    trade_timestamp::date as date,
    SPLIT_PART(base_asset, ':', 2) AS base_asset_clean,
    CASE 
        WHEN base_asset ILIKE '%xyz%' THEN 'XYZ'
        WHEN base_asset ILIKE '%vntl%' THEN 'VNTL'
        WHEN base_asset ILIKE '%flx%' THEN 'FLX'
    END AS provider,
    SUM(fee) as fees,
    SUM(price * size / 2) as volume -- dividing by 2 because our trades data includes records for both sides (buy and sell)
from {{ ref("fact_hyperliquid_perp_trades") }}
where 
    base_asset ilike '%xyz%' OR 
    base_asset ilike '%flx%' OR
    base_asset ilike '%vntl%'
group by 1,2,3