{{ config(materialized="table", snowflake_warehouse="HYPERLIQUID") }}

with
    latest_entry_json as (
        select extraction_date, source_url, source_json
        from {{ source("PROD_LANDING", "raw_hyperliquid_assistance_fund_holdings") }}
        order by extraction_date desc
        limit 1
    )
    , extracted_assistance_fund as (
        select
            distinct
            to_date(to_timestamp(flattened.value:timestamp::INTEGER)) as date
            , flattened.value:balance::float as balance
            , flattened.value:holders_count::integer as holders_count
        from latest_entry_json
        , lateral flatten(input => parse_json(source_json)) as flattened
    )
    , raw_spot_balances as (
        select
            date, from_address, base_asset, total as balance
        from
            {{ source('PC_DBT_DB', 'fact_hyperliquid_spot_balances') }}
        where base_asset = 'HYPE' and from_address = '0xfefefefefefefefefefefefefefefefefefefefe'
    )
    , all_dates AS (
        select date from extracted_assistance_fund
        union
        select date from raw_spot_balances
    )
    , merged AS (
        SELECT
            d.date
            , case
                when d.date >= '2025-08-17' and s.balance is not null then s.balance
                when a.balance is not null then a.balance
                else null
            end as balance
            , a.holders_count
        FROM all_dates d
        LEFT JOIN raw_spot_balances s USING (date)
        LEFT JOIN extracted_assistance_fund a USING (date)
    )
    , per_day as (
        select
            date,
            max(balance) as balance,
            max(holders_count) as holders_count
        from merged
        group by 1
    )
    , daily_assistance_fund as (
        select
            date
            , balance
            , case 
                when lag(balance) over (order by date) is null then balance
                else round(balance - lag(balance) over (order by date), 2)
            end as daily_balance
            , holders_count
        from per_day
    )
select
    date,
    balance,
    daily_balance,
    holders_count,
    'hyperliquid' as app,
    'hyperliquid' as chain,
    'DeFi' as category
from daily_assistance_fund
