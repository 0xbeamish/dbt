{{ config(severity='error') }}

-- Layer A — ATH invariant on the daily fact.
--
-- For every row that reports an ath_usd, that value must be ≥ price_usd. CoinGecko
-- reports an all-time-high as of each day; by definition today's price cannot
-- exceed the all-time high on record. A violation means either CoinGecko hasn't
-- yet updated its ATH for a new high (transient), or the attribute join picked
-- up a stale attribute observation for a future date (bug).
--
-- NULL ath_usd is allowed — historical rows predating the realtime attribute feed
-- don't have an ATH observation at all.

select
    coingecko_token_id,
    price_date,
    price_usd,
    ath_usd
from {{ ref('gold_coingecko_daily_token_observations') }}
where ath_usd is not null
  and price_usd is not null
  and ath_usd < price_usd
