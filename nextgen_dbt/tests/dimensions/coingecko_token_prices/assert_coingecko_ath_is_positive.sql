{{ config(severity='warn') }}

-- Upstream data quality — CoinGecko occasionally reports ath_usd = 0 (or
-- negative) for tokens that do have trading history. These rows are kept in
-- the fact as-is (we don't trunc them; other columns may still be useful),
-- but we want visibility when the count drifts.
--
-- Paired with `assert_coingecko_ath_gte_price`, which gates on same-day
-- `ath < price` internal consistency and excludes zero-ATH to avoid
-- double-reporting the same upstream issue.

select
    coingecko_token_id,
    price_date,
    ath_usd
from {{ ref('gold_coingecko_daily_token_observations') }}
where ath_usd is not null
  and ath_usd <= 0
