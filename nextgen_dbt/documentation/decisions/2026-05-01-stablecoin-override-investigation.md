# Stablecoin Override Investigation — 2026-05-01

**Author:** Peter (Layer 3 — dbt) with Joanna (consumer-pricing lens) + Bolton (semantic eval) + Chris (ratify)
**Outcome:** `coingecko_price_overrides_seed.csv` retains its single Ethereum 2015 genesis row. **Zero of the 23 legacy stablecoin overrides are ported forward.** The legacy `waterfall_stablecoin_prices.sql` macro is untouched and stays in service for legacy consumers at full 23-branch CASE complexity, including the `else 1` fallback.

---

## The principle

The override seed exists to fill gaps where we know the price, to enrich join accuracy. Approximations and fills-of-convenience don't belong; only known-price gap-fills do. If a stablecoin has a coverage gap and we have no externally-verified price for the missing day, NULL is the right answer at the dim layer — consumers handle imputation.

This rule is the seed's contract going forward. Every future seed entry should pass it.

> "I think we only want to use the seed to fill gaps where we know the price and we want to enrich our join accuracy."
> — Chris, ratify message 1572, 2026-05-01

The decision artifacts dated below are how we landed on the rule for this concrete scope; the rule itself is durable.

---

## Investigation goal

The legacy `waterfall_stablecoin_prices` macro carries 22-23 hardcoded stablecoin overrides:

- 2 depeg-constants (`flex-usd → 0.12 post-2025-05-01`, `usdx-money-usdx → 0.01 post-2025-11-01`)
- 2 last-known-price lookups (`anchored-coins-eur`, `celo-nigerian-naira`)
- 18-19 7-day-average smoothings (CELO regional stables, EUR stables, etc.)
- A universal `else 1` fallback for any unmapped stablecoin

The migration question, originally tracked as #4198: which of these 23 should be ported forward into nextgen's `coingecko_price_overrides_seed.csv` so that `gold_coingecko_daily_token_observations` (NEW path) carries the same effective semantics as the legacy macro for consumers querying the cube?

The four-lens pricing eval on 2026-05-01 (Peter / Joanna / Bolton / Slydell — see references) framed the decision tree. This doc captures what we ratified.

---

## The three options evaluated

| Option | Mechanism | Verdict |
|---|---|---|
| (a) PORT-AS-7DAYAVG | Seed gap dates with the legacy macro's recent-7-day-avg constant per token. Matches legacy macro output exactly. | **Rejected.** 7-day-avg is an approximation, not a known price. Produces fixed-line stretches on charts (e.g., `celo-nigerian-naira` would show the same price for 115 consecutive days) — visually misleading. Violates the principle. |
| (b) NULL-ON-GAPS | Drop substitution rows entirely. Let nextgen silver gap-dates surface as NULL; consumer cubes' `SUM(amount_usd)` excludes those transfers naturally. | **Considered, then superseded by (c).** Honest charts; matches the principle. Loses cube coverage for the 35.2% of `celo-nigerian-naira` days that have no price — but that's the same coverage legacy has if you trust its data source rather than its smoothing. |
| (c) PORT-PER-DATE-FROM-LEGACY-FACT | Port real per-date prices from `LEGACY_PROD.fact_coingecko_token_date_adjusted_gold` for dates absent from nextgen silver. Matches Chris's principle (known prices) and the legacy data source (not the legacy macro's smoothing). | **Initially preferred — see Joanna's verification below for what happened.** |

---

## Joanna's empirical (c) verification

Joanna ran a per-token diff between nextgen silver gap dates and legacy fact gap dates for the 8 PORT-AS-DAILY-SUBSTITUTION candidates (full SQL + result table in `~/farm-artemis-data/joanna/planning/2026-05-01-c-verification.md`). Per-token result:

| token | silver gaps | legacy gaps | both gap | port candidates |
|---|---:|---:|---:|---:|
| `anchored-coins-eur` | 101 | 102 | 101 | 0 |
| `celo-nigerian-naira` | 115 | 148 | 115 | 0 |
| `celo-british-pound` | 25 | 37 | 25 | 0 |
| `idrx` | 24 | 25 | 24 | 0 |
| `celo-kenyan-shilling` | 23 | 24 | 23 | 0 |
| `cchf` | 16 | 19 | 16 | 0 |
| `celo-canadian-dollar` | 16 | 20 | 16 | 0 |
| `celo-japanese-yen` | 15 | 19 | 15 | 0 |
| **Total** | **335** | **394** | **335** | **0** |

**Every nextgen silver gap is also a legacy fact gap.** Both pipelines pull from the same CoinGecko upstream — when CG didn't quote a price, neither has data. The legacy macro fills those days with `avg_l7d_coingecko_price` (a 7-day-avg substitution); the legacy fact does not.

(c) thus produces zero seed rows. **(c) collapses to (b).** And under the principle, the result is the same either way: NULL is the answer for those dates.

A small adjacent finding: silver lacks 59 dates that legacy fact has (`silver_has_legacy_gap = (legacy_gaps − both_gap) summed across 8 tokens = 59`). Out of scope for this investigation; tracked separately at **#4224**.

---

## flex-usd retire

`flex-usd` was the only PORT-AS-IS candidate — the legacy macro line 5 hard-codes `$0.12` for dates after 2025-05-01. The first commit on the investigation PR seeded 365 daily rows at $0.12.

Chris ratified retire (message 1574):

> "It appears to be a dead stablecoin. We have no docs as to why it was injected for JUST a year. etc."

Per the principle, $0.12 is a fill-of-convenience — a depeg constant chosen at one point in time, applied to every day in a 365-day range, with no external source to verify the price was actually $0.12 on every one of those days. It doesn't belong.

flex-usd transfers, if any, will return NULL `amount_usd` in the cube. Consumer dashboards that filter to the stablecoin universe will show `flex-usd` rows with missing volume — this is the correct outcome, not a regression. The broader stablecoin-classification retire decision is tracked at **#4216**.

---

## The 14 RETIRE list (sub-2%-gap dead code)

Joanna's curation classified 14 of the 23 overrides as dead code in current prod state — coverage gap < 2% for all 14, and most have zero gap (the COALESCE never falls through). The legacy macro retains them at full complexity for backward compatibility; nextgen relies on the through-feed CoinGecko price with NULL on the rare missing day. Documented at **#4213**.

`usdx-money-usdx`, `tether-eurt`, `stasis-eurs`, `ageur`, `euro-coin`, `celo-euro`, `celo-real-creal`, `bilira`, `brla-digital-brla`, `rupiah-token`, `cghs`, `puso`, `celo-australian-dollar`, `celo-south-african-rand`.

---

## Net retire totals

| Bucket | Tokens | Forward-ported rows | Tracking |
|---|---:|---:|---|
| RETIRE (sub-2%-gap dead code) | 14 | 0 | #4213 |
| PORT-AS-DAILY-SUBSTITUTION → retired-from-forward-port via (c) collapses to (b) | 8 | 0 | this doc + Joanna's (c) verification |
| PORT-AS-IS → retired (flex-usd dead-stablecoin appearance) | 1 | 0 | #4216 |
| **Total retired** | **23** | **0** |  |
| **Genuine known-price gap-fills retained (pre-existing)** | **1** (`ethereum 2015-07-29`) | **1** | n/a (pre-PR seed entry) |

---

## Implications

**At the dim layer:** `gold_coingecko_daily_token_observations` (NEW path) and `daily_token_prices_by_chain` (OLD path) both emit no row for the 335 gap dates spanning the 8 substitution tokens. The cube's `LEFT JOIN` to the price feed returns NULL `price_usd`, which propagates through `amount_native * p.price` to NULL `amount_usd`.

**At the cube SUM layer:** SQL `SUM` skips NULLs silently. So `agg_daily_evm_token_transfer_metrics.transfer_volume_usd` for the affected tokens omits the gap-day transfers from its totals. The cube's row count and unique-sender counts still include those transfers (transfer_count, unique_senders are unaffected) — only USD volume is reduced.

**At the consumer layer:** Andrew's bi-weekly + customer dashboards filtering to the stablecoin universe may show "missing days" for these tokens. The semantic is unambiguous (no price → no USD volume that day), but analysts unfamiliar with the architecture may interpret missing days as a pipeline failure. A coverage-and-interpretability runbook is tracked at **#4223**.

**Legacy consumers:** unchanged. The legacy macro stays in service at full 23-branch complexity per Chris's ratify (message 1550, "no backward deprecation"). Consumers who pull through the legacy stablecoin pipeline see the same `else 1` fallback and the same 7-day-avg smoothing they always have.

---

## The seed's contract going forward

Future entries to `coingecko_price_overrides_seed.csv` must satisfy the principle. The check is:

1. Do we have an externally-verified known price for the (`coingecko_id`, `date`) pair?
2. Is the gap genuinely uncovered upstream (no row in `silver_coingecko_token_unified` AND no row in any other source we already join)?
3. Is the price source a single point-in-time observation, not an approximation, smoothing, or constant-applied-to-a-range?

If all three are yes, seed it. If any is no — even a near-miss like "we have a constant that was true at one point" — leave it NULL. Consumers handle imputation.

The override mechanism is preserved end-to-end; it's not deprecated. We just have a higher bar for what goes in.

---

## Cross-references

### Tracking issues + PRs
- **#4198** — original "port 22 legacy stablecoin overrides forward" tracking issue. Closed via this investigation; this doc closes the loop.
- **#4214** — investigation PR. Closed as no-op (final diff: 1 ETH genesis row, unchanged from pre-PR state). This decision doc replaces it.
- **#4213** — RETIRE list documentation (14 sub-2%-gap tokens; the 8 PORT-AS-DAILY-SUBSTITUTION tokens are now also retired-from-forward-port per (c)/(b)).
- **#4216** — flex-usd retire decision (broader stablecoin-classification implications).
- **#4223** — stablecoin coverage runbook tracker (analyst interpretability for the missing-day semantic).
- **#4224** — silver-lacks-59-dates diagnostic (silver coverage gap relative to legacy fact for 8 tokens; out of scope for this investigation).
- **#4199** — `else 1` vs NULL baseline ratify (separate, not in scope here).
- **#4200** — cube view to NEW gold path (separate; load-bearing critical finding from the 4-lens eval).

### Source-of-truth research docs
- Joanna's override curation (the original 23-token classification): `~/farm-artemis-data/joanna/planning/2026-05-01-stablecoin-override-curation.md`
- Joanna's 3-way diff (A=legacy macro vs B=OLD gold vs C=NEW gold; A↔C 99.96% on shared keys): `~/farm-artemis-data/joanna/planning/2026-05-01-pricing-3way-diff.md`
- Joanna's (c) verification (the empirical "(c) collapses to (b)" finding): `~/farm-artemis-data/joanna/planning/2026-05-01-c-verification.md`
- Bolton's semantic eval (overrides + `else 1` finding): `~/farm-artemis-data/bolton/planning/2026-05-01-coingecko-pricing-semantic-eval.md`
- Bolton's gold-path-diff (OLD-vs-NEW gold ~88% row divergence): `~/farm-artemis-data/bolton/planning/2026-05-01-gold-path-diff.md`

### Operational context
- Operational reset plan (the metrics-mart reset that gates on the pricing migration cluster): `~/farm-artemis-data/peter/planning/2026-04-30-metrics-mart-operational-reset.md`

### Code references
- Legacy waterfall macro (untouched, stays in service): `dbt/macros/coingecko/waterfall_stablecoin_prices.sql`
- Legacy 7-day-avg helper (untouched): `dbt/macros/coingecko/avg_coingecko_price_7d.sql`
- Nextgen override seed: `nextgen_dbt/models/dimensions/coingecko/token_prices/seeds/coingecko_price_overrides_seed.csv`
- Silver consumer of the seed (OLD path, by-id grain): `nextgen_dbt/models/dimensions/coingecko/token_prices/silver/silver_coingecko_token_unified.sql:102-118`
- Silver consumer of the seed (NEW path, daily observations): `nextgen_dbt/models/dimensions/coingecko/token_prices/silver/silver_coingecko_daily_token_observations.sql` (override_rows CTE)

---

## Ratification trail (for posterity)

The decisions above were ratified by Chris in message-numbered comments on 2026-05-01:

- **Message 1550** — legacy waterfall macro stays as-is at full complexity. No backward deprecation.
- **Message 1572** — the seed's principle. "Use the seed to fill gaps where we know the price."
- **Message 1574** — flex-usd retire ("dead stablecoin appearance, no docs as to why it was injected for JUST a year").
- **Message 1576** — recycle the no-op investigation PR as this decision doc.

The convention-form rules are forward-applicable; the ratify-message numbers are durable in the repo's commit + decision-doc history.
