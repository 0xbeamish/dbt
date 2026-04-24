{{ config(severity='warn') }}

-- Layer A — ATH upstream data-quality signal on the daily fact.
--
-- ath_usd is point-in-time: populated only on days CoinGecko reported an ATH,
-- NULL otherwise. In theory CG's same-day `ath >= price`. In practice CG
-- occasionally ships inconsistent snapshots — this is upstream, not our
-- pipeline. Test surfaces the count for drift detection; does NOT block the
-- pipeline (warn, not error).
--
-- 2% tolerance: CoinGecko stores `ath` with coarser decimal precision than
-- `price` (e.g. ath=1.063 while price=1.063134), and `ath` is only updated
-- periodically within a day while `price` is continuous — both sources of
-- sub-percent noise. Only flag when price exceeds stored ATH by a MATERIAL
-- margin. `overshoot_ratio` is exposed so investigations can sort by magnitude.
--
-- NULL ath_usd is allowed and common (gap days, pre-feed history). Zero ATH
-- is upstream bad data — guarded out here so the test doesn't double-report;
-- `assert_coingecko_ath_is_positive` tracks that signal separately.

select
    coingecko_token_id,
    price_date,
    price_usd,
    ath_usd,
    (price_usd - ath_usd) / nullif(ath_usd, 0) as overshoot_ratio
from {{ ref('gold_coingecko_daily_token_observations') }}
where ath_usd is not null
  and ath_usd > 0
  and price_usd is not null
  and ath_usd * 1.02 < price_usd
