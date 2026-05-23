---
title: Legacy pricing waterfall + non-USD-peg / RWA handling
description: How the legacy pipeline prices stablecoin balances and transfers — the three-layer CoinGecko-first waterfall, the explicit per-CG-id fallback allowlist, and the `else 1` default for unlisted tokens.
audience: Engineers + analysts touching the legacy pricing path, designing the nextgen FX-classification surface, or auditing non-USD-peg / RWA token pricing.
last_updated: 2026-05-21
---

# Legacy pricing waterfall + non-USD-peg / RWA handling

> **Pipeline arms reference:** see [`pipeline_arms.md`](../pipeline_arms.md) for the canonical 3-arm framework. This doc covers the **pricing layer** shared across `_all` + `_artemis` upstream; `_p2p` has the same waterfall but a different transfer source. **`_p2p` and `_artemis` arms are SUNSET ENTIRELY in nextgen consumption** — legacy facts retained on disk for historical reference only. Nextgen `_scrubbed` mirrors `_all` arm methodology only.

**Purpose:** the canonical legacy pricing macro + how it handles non-USD-pegged stablecoins (EUR/JPY/CHF/IDR/TRY/BRL/...) and RWA commodity-pegged tokens (XAU / gold-backed). Sibling to [`supply_zeroing.md`](supply_zeroing.md) (the labels macro) and [`transfer_tagging.md`](transfer_tagging.md) (the mint/burn tagging macro).

**File of record:** [`macros/coingecko/waterfall_stablecoin_prices.sql`](../../../../macros/coingecko/waterfall_stablecoin_prices.sql)

---

## §1 — The methodology in one paragraph

Legacy stablecoin pricing is a three-layer `coalesce(...)` waterfall: **(1)** CoinGecko's `shifted_token_price_usd` if present for the `(coingecko_id, date)` tuple — this is the dominant path and is already USD-quoted, so CG handles FX conversion implicitly for any non-USD-peg in CG's coverage; **(2)** if CG is absent, an explicit per-CG-id allowlist of ~22 entries applies a 7-day rolling average via `avg_l7d_coingecko_price(<cg_id>)` — covers most major non-USD pegs (EUR family, Celo's per-fiat tokens, IDR, TRY, BRL) plus two USD-side depeg carve-outs; **(3)** for any `coingecko_id` absent from BOTH the CG feed AND the allowlist, `else 1` applies a flat `$1`/native-unit proxy. The `$1` fallback is correct only for 1:1-USD-pegged stablecoins (USDC / USDT / DAI / ...) and is silently incorrect for any other peg — most notably RWA gold-pegged tokens (XAUt / PAXG / XAUM) whose intrinsic per-token value tracks gold spot (~\$2,000–3,500/oz) rather than \$1.

---

## §2 — The waterfall, verbatim

[`macros/coingecko/waterfall_stablecoin_prices.sql:1-42`](../../../../macros/coingecko/waterfall_stablecoin_prices.sql):

```sql
{% macro waterfall_stablecoin_prices(token_data_name, price_feed_name) %}
coalesce(
    {{price_feed_name}}.shifted_token_price_usd,         -- Layer 1: CG observation
    case
        when {{token_data_name}}.coingecko_id = 'flex-usd' and {{price_feed_name}}.date > '2025-05-01' then .12
        when {{token_data_name}}.coingecko_id = 'anchored-coins-eur' then (select shifted_token_price_usd ...)
        when {{token_data_name}}.coingecko_id = 'celo-nigerian-naira' then (select shifted_token_price_usd ...)
        when {{token_data_name}}.coingecko_id = 'tether-eurt' then ({{ avg_l7d_coingecko_price('tether-eurt') }})
        when {{token_data_name}}.coingecko_id = 'stasis-eurs' then ({{ avg_l7d_coingecko_price('stasis-eurs') }})
        when {{token_data_name}}.coingecko_id = 'ageur' then ({{ avg_l7d_coingecko_price('ageur') }})
        when {{token_data_name}}.coingecko_id = 'euro-coin' then ({{ avg_l7d_coingecko_price('euro-coin') }})
        when {{token_data_name}}.coingecko_id = 'celo-euro' then ({{ avg_l7d_coingecko_price('celo-euro') }})
        when {{token_data_name}}.coingecko_id = 'celo-real-creal' then ({{ avg_l7d_coingecko_price('celo-real-creal') }})
        when {{token_data_name}}.coingecko_id = 'bilira' then ({{ avg_l7d_coingecko_price('bilira') }})
        when {{token_data_name}}.coingecko_id = 'brla-digital-brla' then ({{ avg_l7d_coingecko_price('brla-digital-brla') }})
        when {{token_data_name}}.coingecko_id = 'rupiah-token' then ({{ avg_l7d_coingecko_price('rupiah-token') }})
        when {{token_data_name}}.coingecko_id = 'idrx' then ({{ avg_l7d_coingecko_price('idrx') }})
        when {{token_data_name}}.coingecko_id = 'celo-kenyan-shilling' then ({{ avg_l7d_coingecko_price('celo-kenyan-shilling') }})
        when {{token_data_name}}.coingecko_id = 'cghs' then ({{ avg_l7d_coingecko_price('cghs') }})
        when {{token_data_name}}.coingecko_id = 'celo-japanese-yen' then ({{ avg_l7d_coingecko_price('celo-japanese-yen') }})
        when {{token_data_name}}.coingecko_id = 'puso' then ({{ avg_l7d_coingecko_price('puso') }})
        when {{token_data_name}}.coingecko_id = 'cchf' then ({{ avg_l7d_coingecko_price('cchf') }})
        when {{token_data_name}}.coingecko_id = 'celo-british-pound' then ({{ avg_l7d_coingecko_price('celo-british-pound') }})
        when {{token_data_name}}.coingecko_id = 'celo-australian-dollar' then ({{ avg_l7d_coingecko_price('celo-australian-dollar') }})
        when {{token_data_name}}.coingecko_id = 'celo-canadian-dollar' then ({{ avg_l7d_coingecko_price('celo-canadian-dollar') }})
        when {{token_data_name}}.coingecko_id = 'celo-south-african-rand' then ({{ avg_l7d_coingecko_price('celo-south-african-rand') }})
        when {{token_data_name}}.coingecko_id = 'usdx-money-usdx' and {{price_feed_name}}.date > '2025-11-01' then 0.01
        else 1                                                -- Layer 3: $1 proxy
    end
)
{% endmacro %}
```

### Layer-by-layer semantics

| Layer | Semantics | When it fires |
|---|---|---|
| **1 — CG observation** | `shifted_token_price_usd` directly. Already USD-quoted by CG — implicit FX conversion via CG's pricing infrastructure. | Token is in CG's coverage AND CG emitted a daily observation for the date. The dominant path; most stablecoin-rows resolve here. |
| **2 — Explicit per-CG-id allowlist** | 7-day rolling average from `fact_coingecko_token_date_adjusted_gold` (or inline value for depeg carve-outs). Still CG-derived USD; just averages across a 7d window. | CG observation missing for that `(cg_id, date)` tuple. Falls through Layer 1; matches one of the ~22 enumerated CG IDs. |
| **3 — `else 1`** | Flat `$1` per native unit. Silently incorrect for any non-USD-peg. | CG observation missing AND token's `coingecko_id` is NOT in the Layer 2 allowlist. |

---

## §3 — The Layer 2 allowlist (~22 CG IDs, annotated by peg currency)

| CG ID | Token symbol | Peg currency | Notes |
|---|---|---|---|
| `flex-usd` | FLEX-USD | USD (depeg carve-out) | Pinned to $0.12 after 2025-05-01 — protocol depeg. |
| `anchored-coins-eur` | AEUR | EUR | Inline SQL subquery against `fact_coingecko_token_date_adjusted_gold` (latest row, no 7d avg wrap). |
| `celo-nigerian-naira` | cNGN | NGN (Nigerian Naira) | Same inline subquery shape as AEUR. |
| `tether-eurt` | EURT | EUR | `avg_l7d_coingecko_price()` |
| `stasis-eurs` | EURS | EUR | `avg_l7d_coingecko_price()` |
| `ageur` | EURA / agEUR | EUR | `avg_l7d_coingecko_price()` |
| `euro-coin` | EURC | EUR | `avg_l7d_coingecko_price()` |
| `celo-euro` | cEUR | EUR | `avg_l7d_coingecko_price()` |
| `celo-real-creal` | cREAL | BRL | `avg_l7d_coingecko_price()` |
| `bilira` | TRYB | TRY | `avg_l7d_coingecko_price()` |
| `brla-digital-brla` | BRLA | BRL | `avg_l7d_coingecko_price()` |
| `rupiah-token` | IDRT | IDR | `avg_l7d_coingecko_price()` |
| `idrx` | IDRX | IDR | `avg_l7d_coingecko_price()` |
| `celo-kenyan-shilling` | cKES | KES | `avg_l7d_coingecko_price()` |
| `cghs` | cGHS | GHS | `avg_l7d_coingecko_price()` |
| `celo-japanese-yen` | cJPY | JPY | `avg_l7d_coingecko_price()` |
| `puso` | PUSO | PHP | `avg_l7d_coingecko_price()` |
| `cchf` | cCHF | CHF | `avg_l7d_coingecko_price()` |
| `celo-british-pound` | cGBP | GBP | `avg_l7d_coingecko_price()` |
| `celo-australian-dollar` | cAUD | AUD | `avg_l7d_coingecko_price()` |
| `celo-canadian-dollar` | cCAD | CAD | `avg_l7d_coingecko_price()` |
| `celo-south-african-rand` | cZAR | ZAR | `avg_l7d_coingecko_price()` |
| `usdx-money-usdx` | USDX | USD (depeg carve-out) | Pinned to $0.01 after 2025-11-01 — protocol depeg. |

**Allowlist composition pattern:** the allowlist is built one PR at a time, additive. Most entries are individual EUR-pegs (the ~5 ETH-native EUR stables) + Celo's per-fiat family (cEUR, cREAL, cKES, cGHS, cJPY, cCHF, cGBP, cAUD, cCAD, cZAR — Celo's product is precisely this set) + a few non-Celo pegs (IDRT, IDRX, TRYB, BRLA) + two USD-side depeg carve-outs.

**What's NOT in the allowlist** (but IS in the legacy stablecoin universe per `models/staging/<chain>/fact_<chain>_stablecoin_contracts.sql`): GYEN (JPY, non-Celo), JPYC (JPY, non-Celo), XCHF (CHF, non-Celo), EURCV (EUR, Societe Generale), EURQ (EUR, Quantoz), A7A5 (RUB), XSGD (SGD), XAUM / PAXG / XAUt (XAU — gold). These tokens are universe-included but allowlist-absent — their pricing depends entirely on Layer 1 (CG observation) holding up; any CG outage flips them to Layer 3 `else 1` with silent mis-attribution.

---

## §4 — Coverage gap framing

The waterfall's safety net is enumeration-by-CG-id, not data-driven by peg currency. Two structural consequences:

### (a) Adding a new non-USD-peg stablecoin requires a code edit

When a new EUR-pegged or GBP-pegged stablecoin lands in the legacy universe (via a new entry in `fact_<chain>_stablecoin_contracts.sql`), pricing works **only** as long as CG has the token in its coverage AND emits daily observations. The moment CG drops an observation, the new token's pricing collapses to Layer 3 `else 1` until someone notices and PR-edits the allowlist. The discipline is reactive, not proactive.

### (b) RWA / commodity-pegged tokens have no safety net

XAUt / PAXG / XAUM (gold-pegged) are in the legacy universe but absent from the allowlist. Their per-token intrinsic value tracks gold spot (~\$2,000–3,500 per ounce; 1 PAXG = 1 troy ounce). When CG prices them, Layer 1 returns the correct gold-derived USD (e.g., PAXG ≈ \$3,300). When CG is absent, Layer 3 returns `1`. The worst-case mis-attribution is ~3,300× understatement per token. The legacy pipeline ships with this exposure as a known operational behavior, not a flagged bug.

**Symmetric over/understatement note:** the `else 1` proxy is asymmetric across peg currencies:

- **JPY (GYEN, JPYC)**: 1 JPY ≈ \$0.0064 → treating native as $1 OVERstates by ~156×.
- **IDR (IDRT, IDRX)**: 1 IDR ≈ \$0.000064 → treating native as $1 OVERstates by ~15,000× (but allowlisted, so Layer 2 catches it).
- **EUR (agEUR, EURT, EURS, etc.)**: 1 EUR ≈ \$1.08 → treating native as $1 UNDERstates by ~8%.
- **GBP (celo-british-pound)**: 1 GBP ≈ \$1.27 → treating native as $1 UNDERstates by ~21% (but allowlisted).
- **XAU (PAXG, XAUt, XAUM)**: 1 oz gold ≈ \$3,300 → treating native as $1 UNDERstates by ~3,300×.

The bug magnitude scales with the FX ratio between the peg currency and USD. JPY + IDR + XAU are the largest exposures.

---

## §5 — Interaction with the supply vs transfer paths

The waterfall is consumed in two upstream contexts:

| Context | File | What gets priced |
|---|---|---|
| **Transfer-side** | [`agg_chain_stablecoin_transfers.sql`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql) | Each transfer's USD-denominated `transfer_volume = amount × waterfall_stablecoin_prices(...)` |
| **Supply-side** | Per-chain `fact_<chain>_stablecoin_balances` → `ez_<chain>_stablecoin_metrics_by_address_with_labels.sql` → `agg_daily_stablecoin_breakdown_with_labels_silver` | Each holder's USD-denominated supply contribution |

Both paths share the same waterfall macro, so the Layer 2 allowlist + Layer 3 `else 1` semantics apply uniformly. **Implication:** the same per-token coverage gap manifests on both surfaces. A new non-USD-peg added to the universe but missing from the allowlist is mis-priced symmetrically in supply rollups + transfer aggregates.

**Operational observation worth noting:** depending on which downstream legacy aggregate a comparison view reads, the empirical pricing may diverge from the waterfall — some legacy supply-side aggregates predate the current waterfall or use a different pricing path entirely. Verify the upstream pricing source before treating a legacy aggregate as the FX-converted reference.

---

## §6 — Nextgen alignment

Nextgen's `vw_evm_address_balances_enriched` consumes CG observations via `vw_coingecko_daily_token_observations_by_chain` — the same upstream CG source the legacy waterfall's Layer 1 reads. CG-priced rows therefore land at identical USD values in legacy and nextgen.

Nextgen's safety net is different. The supply cubes (`agg_daily_evm_token_supply`, `agg_daily_evm_token_supply_chain`) wrap `balance_usd` with a `peg_currency`-gated fallback:

```sql
coalesce(balance_usd, case when peg_currency = 'USD' then balance_native end)
```

— surfaced through `vw_evm_address_balances_enriched` via `gold_protocol_contracts.peg_currency`. Non-USD-pegs fall through to NULL instead of `$1`, eliminating the Layer-3 silent mis-attribution class for nextgen. The trade-off is that non-USD-pegs are NULL on CG-absent days rather than $1-proxied — strictly safer but reduces coverage until [`gaps/`](../gaps/) FX-classification work lands.

The legacy Layer 2 allowlist is a useful design input for any per-currency FX dim — it enumerates which non-USD-peg CG IDs already have a hand-rolled FX-aware path. Migrating those entries into a `dim_fx_rates(peg_currency, date) → usd_rate` join would unify nextgen's USD-only guard with full multi-currency coverage.

---

## §7 — Cross-references

- [`overview.md`](overview.md) — legacy methodology overview (supply zeroing + transfer tagging context)
- [`supply_zeroing.md`](supply_zeroing.md) — the labels macro that zeros premint + bridge supply
- [`transfer_tagging.md`](transfer_tagging.md) — the mint/burn tagging macro
- [`asymmetries_verified.md`](asymmetries_verified.md) — supply-vs-transfer methodology asymmetries
- [`per_chain_coverage_matrix.md`](per_chain_coverage_matrix.md) — per-chain participation in legacy labels
- [`../pipeline_arms.md`](../pipeline_arms.md) — 3-arm framework
- [`../flavors/scrubbed.md`](../flavors/scrubbed.md) — nextgen `_scrubbed` canonical filter set
- [`../gaps/`](../gaps/) — known bugs + open design gaps
