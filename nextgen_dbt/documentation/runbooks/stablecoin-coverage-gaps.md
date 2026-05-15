# Stablecoin coverage runbook — interpreting NULL days from upstream CoinGecko gaps

**Authored:** 2026-05-01
**Status:** Active; append new entries as similar gap patterns surface.
**Owners:** analytics engineering (Bolton); analyst escalation routes through `#data-platform`.

## Outcome (lead with this)

For 8 specific stablecoin tokens, `gold_coingecko_daily_token_observations` (the NEW gold C path) emits **no row** on certain dates. Consumer cubes — `agg_daily_evm_token_transfer_metrics` and its grain-projection family — therefore exclude transfers on those dates from `SUM(amount_usd)`. Charts will show no data point; rolling totals will skip the day; downstream metrics (`stablecoin_transfer_volume`, `stablecoin_supply`-derived metrics, etc.) will report a gap rather than a value.

**This is by design, not a pipeline bug.** CoinGecko did not quote a price on those dates, and per the seed contract ratified in #4227 ("seed only fills gaps where we know the price"), the oracle layer does not interpolate, forward-fill, or substitute. Smoothing belongs at the consumer.

## The 8 affected tokens × gap windows

Numbers below are point-in-time as of the runbook's authorship date. Re-run the validation query at the bottom of this doc to refresh.

| coingecko_id | gap_count | first_gap | last_gap | gap_pct |
|---|---:|:---:|:---:|---:|
| `anchored-coins-eur` | 101 | 2023-12-15 | 2024-06-11 | 11.5% |
| `celo-nigerian-naira` | 115 | 2025-06-16 | 2026-04-21 | 35.2% |
| `celo-british-pound` | 25 | 2025-05-04 | 2026-04-21 | 6.8% |
| `idrx` | 24 | 2024-02-03 | 2024-06-06 | 2.9% |
| `celo-kenyan-shilling` | 23 | 2024-05-26 | 2024-07-01 | 3.2% |
| `cchf` | 16 | 2025-06-21 | 2025-12-16 | 4.9% |
| `celo-canadian-dollar` | 16 | 2025-05-16 | 2025-10-08 | 4.4% |
| `celo-japanese-yen` | 15 | 2025-07-19 | 2026-03-17 | 4.6% |

**Total**: 335 distinct (token, date) gap rows across these 8 tokens.

`gap_count` is the count of dates with no CoinGecko observation within the token's active window. `gap_pct` is `gap_count / (active_window_days)`. `celo-nigerian-naira` is the most-affected at 35.2% — analysts looking at NGN-denominated metrics on dashboards covering H2 2025 / Q1 2026 should expect significant missing-day coverage.

## Why the gaps exist

CoinGecko has structural upstream gaps for these specific tokens — the realtime endpoint (`/coins/markets`) and the daily endpoint (`/coins/{id}/market_chart`) both return no row for the gap dates. Joanna's (c) verification (2026-05-01) confirmed both nextgen silver (`silver_coingecko_daily_token_observations` and the legacy-mirror `silver_coingecko_token_unified`) and the legacy `fact_coingecko_token_date_adjusted_gold` fact have **the same missing dates**. No source has data for those (token, date) pairs.

The gaps cluster in a few patterns:
- **Long-tail / low-volume non-USD-pegged stablecoins** (the Celo currency family, IDRX) where CoinGecko's listing coverage is thin.
- **Specific historical windows** where CoinGecko temporarily stopped quoting (e.g., `anchored-coins-eur` Dec 2023 – Jun 2024).
- **Recent stretches** where listings remain spotty (`celo-nigerian-naira` is missing 35.2% of the last ~10 months).

Not a pipeline bug. The pipeline correctly carries through what the upstream provides; absence of an upstream row maps to absence of a downstream row.

## How consumers should interpret missing days

When you see a missing day on a chart or a NULL value in a query result for one of these 8 tokens within its gap window:

| Symptom | Correct interpretation | What NOT to infer |
|---|---|---|
| Chart shows no data point on date `D` for `celo-nigerian-naira` | Upstream CoinGecko didn't quote on date `D`. Pipeline is healthy. | Token is not dormant. Pipeline is not broken. |
| `SELECT SUM(transfer_volume_usd) ... WHERE token_symbol = 'NGN'` returns smaller than expected | Per-row transfers on gap dates have NULL `amount_usd`; Snowflake's `SUM` skips NULLs. The volume-on-the-day-when-CG-quoted is included; volume-on-the-gap-day is not. | Token didn't transact that day. Volume actually dropped. |
| Daily cube has no row for `(date='2026-04-15', contract_address=<reusd-on-celo>)` | Cube's source view (`vw_evm_token_transfers_enriched`) couldn't price transfers because `gold_coingecko_daily_token_observations` had no row for that (token, date). | Token wasn't transferred. Contract was inactive. |

**Consumer-side smoothing options** (apply per analysis context, NOT in the cube):

- **Forward-fill** to the most recent quoted price: `last_value(price_usd ignore nulls) over (partition by coingecko_token_id order by price_date)`. Reasonable for stablecoins close to peg; loses signal during depeg events.
- **Backward-fill** for retrospective analysis: `first_value(price_usd ignore nulls) over (...)`. Same trade-off in reverse.
- **Linear interpolation**: applies when both endpoints exist; `(prev + next) / 2` or proportional. Only works when gap is bounded.
- **Treat as zero / exclude**: appropriate when the analysis is "what we observed" rather than "estimated total" — e.g., parity tests against legacy.
- **Convert via FX cross-rate**: for non-USD-pegged currencies (`celo-nigerian-naira` → NGN/USD via an external FX feed), bypass CoinGecko entirely. Belongs in the consumer layer.

Pick one explicitly and document it. Different consumers will reasonably make different choices; the oracle layer staying silent is what enables that.

## What the oracle layer is NOT doing (durable rule, per #4227)

- **No interpolation.** The oracle does not compute synthetic prices for gap dates. If we don't have a real quote, we don't emit a row.
- **No forward-fill / backward-fill.** Carrying yesterday's price into today silently overstates stability and hides the gap.
- **No `else 1` USD default.** Legacy's `waterfall_stablecoin_prices.sql` had a catch-all `else 1` for unknown tokens; the C path explicitly retired that. A token we can't price returns NULL, not a phantom $1. (See `nextgen_dbt/models/dimensions/coingecko/token_prices/CLAUDE.md` "Shape b — gap-day handling" for the design rationale.)
- **No automatic substitution from external feeds.** If a non-USD-pegged stablecoin needs FX-cross-rate pricing, that lands in the consumer query, not in the oracle. The oracle's job is "what CoinGecko quoted"; transformations belong at the consumer.

The seed CSV `nextgen_dbt/models/dimensions/coingecko/token_prices/seeds/coingecko_price_overrides_seed.csv` exists as a deliberate-override channel, but per #4227 only fills gaps **where we know the price** (e.g., the Ethereum 2015-07-29 genesis presale row at $0.31 — a verifiable historical fact, not a smoothing decision). Per-token gap windows above do NOT qualify for seed overrides because the price genuinely is not known.

## Convention: how to add new tokens to this runbook

When similar gap patterns surface for other stablecoins (or other coingecko_ids that drive cube `amount_usd` computation):

1. Confirm both nextgen silver AND legacy fact have the gap (Joanna (c)-verification pattern). If only nextgen has the gap, the issue is a pipeline bug, not an upstream gap — file as a different class of issue.
2. Open a follow-up issue referencing this runbook by path.
3. Append a row to the table above with the same shape: `coingecko_id | gap_count | first_gap | last_gap | gap_pct`.
4. If the new token's gap pattern surfaces a class of behavior not covered by the existing "Why the gaps exist" or "How consumers should interpret" sections, extend those sections rather than adding token-specific carve-outs. Convention scales; per-token narrative does not.
5. The runbook is the durable artifact. The issue tracker captures the moment-in-time discovery; the runbook captures the rule that applies forward.

## Validation query

Refresh the gap-count table by running this against current prod state. Read-only; safe to run on `NEXTGEN_EVM_MEDIUM`.

```sql
use warehouse NEXTGEN_EVM_MEDIUM;

with token_window as (
    -- Active window per token: from the first to the last observed date
    select
        coingecko_token_id,
        min(price_date) as first_observed,
        max(price_date) as last_observed
    from GOLD.COINGECKO_TOKEN_PRICES.DAILY_EVM_TOKEN_OBSERVATIONS
    where coingecko_token_id in (
        'anchored-coins-eur', 'celo-nigerian-naira', 'celo-british-pound',
        'idrx', 'celo-kenyan-shilling', 'cchf', 'celo-canadian-dollar',
        'celo-japanese-yen'
    )
    group by 1
),
calendar as (
    select dateadd(day, seq4(), tw.first_observed)::date as cal_date,
           tw.coingecko_token_id
    from token_window tw,
         table(generator(rowcount => 5000)) g
    where dateadd(day, seq4(), tw.first_observed) <= tw.last_observed
),
observed as (
    select coingecko_token_id, price_date as observed_date
    from GOLD.COINGECKO_TOKEN_PRICES.DAILY_EVM_TOKEN_OBSERVATIONS
    where coingecko_token_id in (
        'anchored-coins-eur', 'celo-nigerian-naira', 'celo-british-pound',
        'idrx', 'celo-kenyan-shilling', 'cchf', 'celo-canadian-dollar',
        'celo-japanese-yen'
    )
)
select
    c.coingecko_token_id,
    count(*) as gap_count,
    min(c.cal_date) as first_gap,
    max(c.cal_date) as last_gap,
    round(count(*)::float / count(distinct c.cal_date) over (partition by c.coingecko_token_id) * 100, 1) as gap_pct
from calendar c
left join observed o
  on c.coingecko_token_id = o.coingecko_token_id
  and c.cal_date = o.observed_date
where o.observed_date is null
group by c.coingecko_token_id
order by gap_count desc;
```

If the counts shift materially from the table above (new gaps surfaced, old gaps filled by a CoinGecko backfill), refresh the table in this doc and link the discovery in the cross-references section below.

## Cross-references

- **#4227** — decision doc PR (merged): seed-fills-only-when-known-price; `else 1` retirement; no oracle-side interpolation. Full investigation context.
- **#4223** — this runbook tracker.
- **#4214** — closed companion PR (related context).
- **#4216** — `flex-usd` retire decision (separate token-class triage).
- **#4224** — silver-lacks-59-dates diagnostic (separate coverage finding; different root cause class).
- **#4200** — OLD vs NEW gold path swap (related — the cube swap will surface these gaps as user-visible NULLs once cubes consume the C path).
- **Joanna's (c) verification:** `~/farm-artemis-data/joanna/planning/2026-05-01-c-verification.md`
- **Joanna's override curation:** `~/farm-artemis-data/joanna/planning/2026-05-01-stablecoin-override-curation.md`
- **Coingecko domain CLAUDE.md** "Shape b — gap-day handling": `nextgen_dbt/models/dimensions/coingecko/token_prices/CLAUDE.md` — the design rationale for NULL-passthrough vs `else 1`.
- **Bolton's pricing semantic eval:** `~/farm-artemis-data/bolton/planning/2026-05-01-coingecko-pricing-semantic-eval.md` — broader context on legacy vs nextgen pricing semantic divergence (the 22 missing legacy stablecoin overrides; the `else 1` removal).
- **Cube descriptions** that surface this runbook: `agg_daily_evm_token_transfer_metrics` and the daily-cube grain-projection family in `nextgen_dbt/models/metrics/cubes/schema.yml`.
