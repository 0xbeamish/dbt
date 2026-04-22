{{ config(severity='error') }}

-- Layer A — ATL invariant on the daily fact.
--
-- For every row that reports an atl_usd, that value must be ≤ price_usd. An
-- all-time-low can only hold if today's price is at or above it. A violation
-- indicates CoinGecko missed a new low OR the attribute join picked up a stale
-- snapshot.
--
-- NULL atl_usd is allowed for historical rows predating the realtime feed.

select
    coingecko_token_id,
    price_date,
    price_usd,
    atl_usd
from {{ ref('gold_coingecko_daily_token_observations') }}
where atl_usd is not null
  and price_usd is not null
  and atl_usd > price_usd
