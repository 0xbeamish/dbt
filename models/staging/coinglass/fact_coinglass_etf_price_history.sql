{{
    config(
        materialized='incremental',
        unique_key=['asset', 'ticker', 'date'],
        incremental_strategy='merge',
        snowflake_warehouse='COMMON'
    )
}}

-- Daily OHLCV price history per ETF ticker from /api/etf/{asset}/price/history
-- Provides historical volume data (in shares) and ETF market prices
-- Volume in USD = volume (shares) * close price

{% set assets = [
    ('bitcoin', 'raw_coinglass_bitcoin_etf_price_history'),
    ('ethereum', 'raw_coinglass_ethereum_etf_price_history'),
] %}

{% for asset_name, source_table in assets %}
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
        , to_date(to_timestamp(record.value:time::bigint / 1000)) as date
        , nullif(record.value:open, '')::double as open
        , nullif(record.value:high, '')::double as high
        , nullif(record.value:low, '')::double as low
        , nullif(record.value:close, '')::double as close
        , nullif(record.value:volume, '')::double as volume_shares
        , r.extraction_date
    from raw_{{ asset_name }} r,
    lateral flatten(input => parse_json(r.source_json):data) record
    where record.value:ticker is not null
        and record.value:time is not null
)

-- Deduplicate: keep latest extraction per (asset, ticker, date)
, parsed_{{ asset_name }} as (
    select *
    from parsed_{{ asset_name }}_raw
    qualify row_number() over (
        partition by ticker, date
        order by extraction_date desc
    ) = 1
)
{% endfor %}

-- Union all assets
, combined as (
    {% for asset_name, _ in assets %}
    select
        asset
        , ticker
        , date
        , open
        , high
        , low
        , close
        , volume_shares
        , volume_shares * close as volume_usd
        , extraction_date
    from parsed_{{ asset_name }}
    {% if not loop.last %}union all{% endif %}
    {% endfor %}
)

select
    asset
    , ticker
    , date
    , open
    , high
    , low
    , close
    , volume_shares
    , volume_usd
    , extraction_date
    , sysdate() as created_on
    , sysdate() as modified_on
from combined
where date is not null
    and ticker is not null
