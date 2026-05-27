{{
    config(
        materialized='incremental',
        unique_key=['asset', 'ticker', 'date'],
        incremental_strategy='merge',
        snowflake_warehouse='COMMON'
    )
}}

-- Generic ETF flow history: UNIONs all asset landing tables into a single model
-- Replaces 4 asset-specific fact tables (bitcoin, ethereum, solana, xrp)

-- Prices from CoinGecko for all assets via the asset map seed
with prices as (
    select
        am.asset
        , p.date
        , p.shifted_token_price_usd as price_usd
    from {{ ref('seed_coinglass_to_coingecko_asset_map') }} am
    inner join {{ ref('fact_coingecko_token_date_adjusted_gold') }} p
        on am.coingecko_id = p.coingecko_id
)

-- Historical Solana seed data (Jul 1, 2025 - Jan 30, 2026) from Blockworks Research
-- Coinglass API takes over from 2026-02-02 onward
, solana_seed as (
    select
        'solana' as asset
        , to_date(s.date) as date
        , s.ticker
        , s.net_flow_usd as flow_usd
        , null::double as aggregate_flow_usd
        , to_timestamp('2025-07-01 00:00:00') as extraction_date
    from {{ ref('seed_solana_etf_historical_flows') }} s
    where to_date(s.date) < '2026-02-02'
)

-- Parse a single landing table into flattened per-ticker flows
{% set assets = [
    ('bitcoin', 'raw_coinglass_bitcoin_etf_flow_history'),
    ('ethereum', 'raw_coinglass_ethereum_etf_flow_history'),
    ('solana', 'raw_coinglass_solana_etf_flow_history'),
    ('xrp', 'raw_coinglass_xrp_etf_flow_history'),
    ('hyperliquid', 'raw_coinglass_hyperliquid_etf_flow_history'),
] %}

{% for asset_name, source_table in assets %}
, raw_{{ asset_name }} as (
    select
        source_json
        , extraction_date
    from {{ source("PROD_LANDING", source_table) }}
    where 1=1
    {% if is_incremental() %}
        and extraction_date > (select max(extraction_date) from {{ this }} where asset = '{{ asset_name }}')
    {% endif %}
)

, parsed_{{ asset_name }} as (
    select
        '{{ asset_name }}' as asset
        , to_date(to_timestamp(day_record.value:timestamp::bigint / 1000)) as date
        , nullif(day_record.value:flow_usd, '')::double as aggregate_flow_usd
        , nullif(day_record.value:price_usd, '')::double as price_usd
        , day_record.value:etf_flows as etf_flows_array
        , r.extraction_date
    from raw_{{ asset_name }} r,
    lateral flatten(input => parse_json(r.source_json):data) day_record
    where day_record.value:timestamp is not null
)

, flattened_{{ asset_name }} as (
    select
        asset
        , date
        , aggregate_flow_usd
        , flow.value:etf_ticker::string as ticker
        , nullif(flow.value:flow_usd, '')::double as flow_usd
        , extraction_date
    from parsed_{{ asset_name }},
    lateral flatten(input => parsed_{{ asset_name }}.etf_flows_array) flow
    where flow.value:etf_ticker is not null
)
{% endfor %}

-- Union all assets
, all_flows_raw as (
    {% for asset_name, _ in assets %}
    select asset, date, ticker, flow_usd, aggregate_flow_usd, extraction_date
    from flattened_{{ asset_name }}
    {% if not loop.last %}union all{% endif %}
    {% endfor %}

    union all

    -- Solana historical seed data
    select asset, date, ticker, flow_usd, aggregate_flow_usd, extraction_date
    from solana_seed
)

-- Deduplicate: keep the latest extraction for each (asset, date, ticker)
, all_flows as (
    select *
    from all_flows_raw
    qualify row_number() over (
        partition by asset, date, ticker
        order by extraction_date desc
    ) = 1
)

-- Join prices and starting balances, compute cumulative holdings
, with_cumulative as (
    select
        f.asset
        , f.date
        , f.ticker
        , f.flow_usd
        , f.aggregate_flow_usd
        , coalesce(p.price_usd, 0) as price_usd
        , sum(coalesce(f.flow_usd, 0)) over (
            partition by f.asset, f.ticker
            order by f.date
            rows between unbounded preceding and current row
        ) as cumulative_flow_usd
        -- Cumulative native holdings = starting_balance + sum(flow_usd / price)
        , coalesce(sb.starting_balance_native, 0)
            + sum(coalesce(f.flow_usd / nullif(p.price_usd, 0), 0)) over (
                partition by f.asset, f.ticker
                order by f.date
                rows between unbounded preceding and current row
            ) as cumulative_holdings_native
        , f.extraction_date
    from all_flows f
    left join prices p
        on f.asset = p.asset
        and f.date = p.date
    left join {{ ref('seed_etf_starting_balances') }} sb
        on f.asset = sb.asset
        and f.ticker = sb.ticker
)

select
    date
    , asset
    , ticker
    , flow_usd
    , round(flow_usd / nullif(price_usd, 0), 8) as flow_native
    , cumulative_flow_usd
    , cumulative_holdings_native
    , price_usd
    , aggregate_flow_usd as total_market_flow_usd
    , extraction_date
    , sysdate() as created_on
    , sysdate() as modified_on
from with_cumulative
where date is not null
    and ticker is not null
