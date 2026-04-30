{{
    config(
        materialized='incremental',
        unique_key=['asset', 'ticker', 'date'],
        incremental_strategy='merge',
        snowflake_warehouse='COMMON'
    )
}}

-- Generic ETF history by issuer: UNIONs bitcoin + ethereum landing tables
-- Replaces 2 asset-specific fact tables
-- Note: Only bitcoin has real holdings data; ethereum API returns data too

{% set assets = [
    ('bitcoin', 'raw_coinglass_bitcoin_etf_history_by_issuer', 'btc_holdings'),
    ('ethereum', 'raw_coinglass_ethereum_etf_history_by_issuer', 'eth_holdings'),
] %}

{% for asset_name, source_table, holdings_key in assets %}
{% if not loop.first %}, {% endif %}
{% if loop.first %}with {% endif %}
raw_{{ asset_name }} as (
    select
        source_json
        , extraction_date
    from {{ source("PROD_LANDING", source_table) }}
    where 1=1
    {% if is_incremental() %}
        and extraction_date > (select max(extraction_date) from {{ this }} where asset = '{{ asset_name }}')
    {% endif %}
)

, parsed_{{ asset_name }}_raw as (
    select
        '{{ asset_name }}' as asset
        , record.value:ticker::string as ticker
        , to_date(to_timestamp(record.value:assets_date::bigint / 1000)) as date
        , to_date(to_timestamp(record.value:market_date::bigint / 1000)) as market_date
        , nullif(record.value:{{ holdings_key }}, '')::double as holdings_native
        , nullif(record.value:net_assets, '')::double as net_assets_usd
        , nullif(record.value:premium_discount, '')::double as premium_discount_percent
        , nullif(record.value:nav, '')::double as nav
        , nullif(record.value:market_price, '')::double as market_price
        , nullif(record.value:shares_outstanding, '')::double as shares_outstanding
        , r.extraction_date
    from raw_{{ asset_name }} r,
    lateral flatten(input => parse_json(r.source_json):data) record
    where record.value:ticker is not null
        and record.value:assets_date is not null
)

-- Deduplicate: keep latest extraction per (ticker, date)
, parsed_{{ asset_name }} as (
    select *
    from parsed_{{ asset_name }}_raw
    qualify row_number() over (
        partition by ticker, date
        order by extraction_date desc
    ) = 1
)

, with_changes_{{ asset_name }} as (
    select
        *
        , holdings_native - lag(holdings_native) over (
            partition by ticker
            order by date
        ) as holdings_change_24h
        , net_assets_usd - lag(net_assets_usd) over (
            partition by ticker
            order by date
        ) as net_assets_change_24h_usd
    from parsed_{{ asset_name }}
)
{% endfor %}

-- Union all assets
, combined as (
    {% for asset_name, _, _ in assets %}
    select
        asset
        , ticker
        , date
        , market_date
        , holdings_native
        , net_assets_usd
        , premium_discount_percent
        , nav
        , market_price
        , shares_outstanding
        , holdings_change_24h
        , net_assets_change_24h_usd
        , extraction_date
    from with_changes_{{ asset_name }}
    {% if not loop.last %}union all{% endif %}
    {% endfor %}
)

select
    asset
    , ticker
    , date
    , market_date
    , holdings_native
    , net_assets_usd
    , premium_discount_percent
    , nav
    , market_price
    , shares_outstanding
    , holdings_change_24h
    , net_assets_change_24h_usd
    , extraction_date
    , sysdate() as created_on
    , sysdate() as modified_on
from combined
where date is not null
    and ticker is not null
