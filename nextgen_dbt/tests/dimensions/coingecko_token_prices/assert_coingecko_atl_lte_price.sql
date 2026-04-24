{{ config(severity='warn') }}

-- Layer A — ATL upstream data-quality signal on the daily fact.
--
-- atl_usd is point-in-time: populated only on days CoinGecko reported an ATL,
-- NULL otherwise. In theory CG's same-day `atl <= price`. In practice CG
-- occasionally ships inconsistent snapshots — this is upstream, not our
-- pipeline. Test surfaces the count for drift detection; does NOT block the
-- pipeline (warn, not error).
--
-- 2% tolerance: CoinGecko stores `atl` with coarser decimal precision than
-- `price` and updates it periodically within a day, producing sub-percent
-- drift. Only flag when price falls below stored ATL by a MATERIAL margin.
-- `undershoot_ratio` is exposed so investigations can sort by magnitude.
--
-- NULL atl_usd is allowed and common (gap days, pre-feed history). Zero ATL
-- is upstream bad data — guarded out here so the test doesn't double-report;
-- `assert_coingecko_atl_is_positive` tracks that signal separately.

select
    coingecko_token_id,
    price_date,
    price_usd,
    atl_usd,
    (atl_usd - price_usd) / nullif(atl_usd, 0) as undershoot_ratio
from {{ ref('gold_coingecko_daily_token_observations') }}
where atl_usd is not null
  and atl_usd > 0
  and price_usd is not null
  and atl_usd > price_usd * 1.02
