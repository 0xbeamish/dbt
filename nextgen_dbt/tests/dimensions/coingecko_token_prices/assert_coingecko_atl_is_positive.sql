{{ config(severity='warn') }}

-- Upstream data quality — CoinGecko occasionally reports atl_usd = 0 (or
-- negative). Kept in the fact as-is; flagged here for visibility. Paired
-- with `assert_coingecko_atl_lte_price`, which gates on same-day `atl > price`
-- internal consistency and excludes zero-ATL to avoid double-reporting.

select
    coingecko_token_id,
    price_date,
    atl_usd
from {{ ref('gold_coingecko_daily_token_observations') }}
where atl_usd is not null
  and atl_usd <= 0
