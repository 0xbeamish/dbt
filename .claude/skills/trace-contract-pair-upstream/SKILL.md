---
name: trace-contract-pair-upstream
description: "Use when an analyst (or Chris) flags chain-grain or contract-grain divergence between legacy / parity / nextgen values for a contract pair in CORE.QUALITY_HUB. Walks the standard upstream trace to identify whether the divergence is structural (filter / classification semantics), operational (timing / pricing-join lag), universe-drift (dim coverage gap), or pricing-shape (A-vs-B-vs-C). Outputs a plan doc + per-pair empirical summary."
argument-hint: "<contract_1> <date> [<contract_2>] [chain=ethereum]"
---

# Trace Contract Pair Upstream

Walk the standard upstream trace for a contract pair flagged with legacy/parity/nextgen divergence in `CORE.QUALITY_HUB.agg_comparison_*`. Classify the root cause and produce a plan doc + report-back.

**Persona:** Analytics engineer who treats divergences as data — not bugs by default. Distinguishes between structural (semantic) divergence (expected; ratify decision), operational lag (today-only; self-resolving), universe drift (rollout gap), and pricing-shape (A-vs-B-vs-C). Never recommends a code change without classifying the divergence type first.

## When to invoke

**Standard triggers:**
- Chris or Lumbergh flags a screenshot / dashboard / chart showing one arm (usually nextgen) dramatically higher or lower than another (usually legacy) for one or more stablecoin contracts.
- QH `agg_comparison_chain_contract_date` shows non-trivial `rel_diff_legacy_vs_raw` outside threshold for a contract pair and an analyst asks "why?".
- A new contract is being added to the cube universe and someone wants to know if its nextgen vs legacy ratio is structurally normal or anomalous.
- A `pass`-status row flips to `warn` or `fail` overnight on one specific contract.

**When NOT to invoke:**
- For a chain-wide rollup divergence (no specific contracts in scope) — use a different lens (chain-grain rollup analysis).
- For pricing shape questions across all stablecoins — reuse the 3-way pricing diff methodology, not this skill.
- For "is this contract in protocol_contracts at all" questions — that's a universe-drift question; reuse a universe-drift inventory pass.

## Arguments

Parse `$ARGUMENTS`:
- `<contract_1>` (required, positional 1): EVM contract address, 0x-prefixed, mixed-case OK (will lower-case)
- `<date>` (required, positional 2): block_date in `YYYY-MM-DD` format (the date Chris flagged)
- `<contract_2>` (optional, positional 3 OR named): second contract for pair-style investigation
- `chain=<chain>` (optional, named, default `ethereum`)

Note: required positionals (`<contract_1>` + `<date>`) come first so positional parsing stays stable regardless of whether `<contract_2>` is provided.

Example: `/trace-contract-pair-upstream 0x4c9edd5852cd905f086c759e8383e09bff1e68b3 2026-05-17 0xdAC17F958D2ee523a2206206994597C13D831ec7`

## Procedure

### SQL template note — single-contract vs pair invocations

All SQL blocks below show the pair-invocation form: `IN (lower('<contract_1>'), lower('<contract_2>'))`. When the skill is invoked with only `<contract_1>` (no `<contract_2>`), **replace that clause with `= lower('<contract_1>')` in every query before executing.** Otherwise the executing agent will filter on the literal string `'<contract_2>'` and silently return zero matches. (Single-contract invocations are valid and common — single-contract drift triage doesn't need a pair.)

All diagnostic queries include `LIMIT` clauses per the repo's CLAUDE.md query-discipline rule. The limits are sized to the expected row count (small) — if you see the limit hit on a properly-scoped query, that itself is a signal worth investigating.

### Step 1 — Acknowledge + scope

**If invoked via a Telegram-connected context** (i.e. the invocation arrives from a Telegram channel and the harness exposes the reply tool), reply with an ack: "On it: tracing <contract_1>[+<contract_2>] divergence on <date>. ETA ~30 min for the standard structural/operational classification; longer if §D triggers a 3-way A-vs-B-vs-C pricing diff." Otherwise skip this step — the skill works equally well when invoked from CI, another agent, or a local shell.

Confirm contract canonicalization with a quick lookup in `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS`:

```sql
SELECT contract_address, token_symbol, protocol_code, protocol_name, asset_class, peg_currency, is_current
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
WHERE chain = '<chain>'
  AND lower(contract_address) IN (lower('<contract_1>'), lower('<contract_2>'))
  AND is_current = TRUE
LIMIT 10;
```

If a contract is missing here, the divergence may be a **universe-drift gap** (see Step 4 §B).

### Step 2 — Three-way pull from CORE.QUALITY_HUB (the empirical baseline)

Single query covering all 6 metrics + 5-day window (matches the §A "5+ days" trigger threshold below):

```sql
SELECT block_date, contract_address, metric,
       legacy_value, parity_value, nextgen_value, external_value, status_overall,
       rel_diff_legacy_vs_raw, rel_diff_legacy_vs_scrubbed
FROM CORE.QUALITY_HUB.AGG_COMPARISON_CHAIN_CONTRACT_DATE
WHERE block_date BETWEEN dateadd(day, -5, '<date>') AND '<date>'
  AND chain = '<chain>'
  AND lower(contract_address) IN (lower('<contract_1>'), lower('<contract_2>'))
  AND metric IN (
    'stablecoin_transfer_volume_all',
    'stablecoin_transfer_volume_p2p',
    'stablecoin_dau',
    'stablecoin_transfer_count',
    'stablecoin_supply',
    'stablecoin_tokenholder_count'
  )
ORDER BY block_date DESC, contract_address, metric
LIMIT 100;
```

If the divergence pattern only appears on `<date>` and previous days look normal → **operational** (Step 4 §C). If the divergence is consistent across 5+ days → **structural** (Step 4 §A).

### Step 3 — Drill into underlying cubes when QH shows NULL on any arm

If `legacy_value`, `parity_value`, or `nextgen_value` is NULL but the others have values, identify why by reading the underlying cube directly.

**Nextgen cube (production):**
```sql
SELECT block_date, contract_address, token_symbol,
       SUM(transfer_volume_usd) AS volume_usd,
       SUM(transfer_volume_native) AS volume_native,
       SUM(transfer_count) AS tx_count
FROM METRICS.EVM.DAILY_TOKEN_TRANSFER_METRICS
WHERE block_date = '<date>' AND chain = '<chain>'
  AND lower(contract_address) IN (lower('<contract_1>'), lower('<contract_2>'))
GROUP BY block_date, contract_address, token_symbol
LIMIT 100;
```

**Parity cube (legacy methodology, C-priced):**
```sql
SELECT block_date, contract_address, token_symbol,
       SUM(transfer_volume_usd) AS volume_usd,
       SUM(transfer_volume_native) AS volume_native,
       SUM(transfer_count) AS tx_count
FROM METRICS.EVM.PARITY_DAILY_TOKEN_TRANSFER_METRICS
WHERE block_date = '<date>' AND chain = '<chain>'
  AND lower(contract_address) IN (lower('<contract_1>'), lower('<contract_2>'))
GROUP BY block_date, contract_address, token_symbol
LIMIT 100;
```

**Pricing check:**
```sql
SELECT date, contract_address, symbol, price
FROM GOLD.COINGECKO_TOKEN_PRICES.DAILY_TOKEN_PRICES_BY_CHAIN
WHERE date = '<date>' AND chain = '<chain>'
  AND lower(contract_address) IN (lower('<contract_1>'), lower('<contract_2>'))
LIMIT 10;
```

**Legacy direct read (LEGACY_PROD / PC_DBT_DB.PROD) — chain-parametric:**
```sql
-- Replace <chain> in the table name, e.g. fact_ethereum_stablecoin_metrics_all,
-- fact_polygon_stablecoin_metrics_all, etc. Legacy facts exist per chain.
SELECT date, contract_address, SUM(stablecoin_transfer_volume_all_usd) AS legacy_val
FROM PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_METRICS_ALL
WHERE date = '<date>'
  AND lower(contract_address) IN (lower('<contract_1>'), lower('<contract_2>'))
GROUP BY date, contract_address
LIMIT 100;
```

If `<chain>` doesn't have a legacy `fact_<chain>_stablecoin_metrics_all` fact (some newer chains may not), skip this query and proceed with the cube-only comparison.

**Interpretation rubric:**

| nextgen native | nextgen usd | pricing in GOLD | parity usd | meaning |
|---|---|---|---|---|
| > 0 | NULL | available | populated | **Operational (Step 4 §C)** — pricing-join lag |
| > 0 | populated | available | populated | All flowing; check structural divergence (Step 4 §A) |
| > 0 | populated | unavailable | populated | **Pricing-shape gap (Step 4 §D)** — nextgen cube reading non-GOLD pricing; A-vs-B-vs-C migration question |
| NULL | NULL | available | populated | Cube didn't materialize a row — universe drift or upstream gap (Step 4 §B/D) |
| > 0 | NULL | unavailable | populated | **Pricing-shape gap (Step 4 §D)** — A-vs-B-vs-C migration question |

### Step 4 — Classify the root cause

#### §A — Structural divergence (legacy ↔ nextgen consistently differ across days)

**Trigger pattern:** divergence is consistent across 5+ days (matches the 5-day window pulled in Step 2); same direction; status `pass` (within tolerance) but Chris flagged it as "much higher/lower".

**Where it originates (in order of frequency):**

1. **`_all` filter semantics** — nextgen `_all` filter = `labeled_transfer_type NOT IN ('mint','burn')`; legacy `_all` = `amount_usd > 0` + intra-CEX tx-level exclusion + `from != to`. Nextgen keeps `contract_to_contract` + `cex_internal` + near-zero rows + self-transfers that legacy drops.
2. **`_p2p` filter semantics** — nextgen `_p2p` = `labeled_transfer_type = 'p2p'`; legacy `_p2p` = `p2p` + `cex_deposit` + `cex_withdrawal` − intra-CEX. Note: `_p2p` is sunset in nextgen per the ratified flavor design — see `nextgen_dbt/documentation/metrics/pipeline_arms.md` for context.
3. **DAU / count overshoots** — nextgen counts include self-transfers + NULL-amount rows that legacy filters out.

**Diagnostic — per-type breakdown to confirm:**
```sql
SELECT contract_address, token_symbol, labeled_transfer_type,
       SUM(transfer_volume_usd) AS volume_usd,
       SUM(transfer_volume_native) AS volume_native,
       SUM(transfer_count) AS tx_count
FROM METRICS.EVM.DAILY_TOKEN_METRICS_SYMBOL_TRANSFER_TYPE
WHERE block_date = '<date>' AND chain = '<chain>'
  AND lower(contract_address) IN (lower('<contract_1>'), lower('<contract_2>'))
GROUP BY contract_address, token_symbol, labeled_transfer_type
ORDER BY contract_address, volume_native DESC
LIMIT 100;
```

Smoking gun: `contract_to_contract` + `cex_internal` rows being large relative to `p2p` + `cex_deposit` + `cex_withdrawal`.

**Classification:** REAL DIVERGENCE / SEMANTIC. Ratify direction TBD per cube-rollout decision queue.

#### §B — Universe drift (legacy has values, nextgen has zero rows)

**Trigger pattern:** nextgen `transfer_volume_native = 0` rows OR contract entirely missing from `METRICS.EVM.DAILY_TOKEN_TRANSFER_METRICS` despite being in legacy.

**Where it originates:**
- Contract is in `protocol_contracts_seed.csv` but not in `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS` (silver/gold dim refresh gap).
- Contract is in the seed and the dim but `is_current = FALSE` or `asset_class != 'stablecoin'`.
- Contract is recently classified-as-stablecoin and the detection bridge hasn't backfilled yet.

**Diagnostic:**
```sql
SELECT 'in_dim_current_stablecoin' as bucket, COUNT(*) as count
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
WHERE chain = '<chain>' AND lower(contract_address) IN (lower('<contract_1>'), lower('<contract_2>'))
  AND is_current = TRUE AND asset_class = 'stablecoin'
UNION ALL
SELECT 'in_nextgen_cube_<date>' as bucket, COUNT(*) as count
FROM METRICS.EVM.DAILY_TOKEN_TRANSFER_METRICS
WHERE block_date = '<date>' AND chain = '<chain>'
  AND lower(contract_address) IN (lower('<contract_1>'), lower('<contract_2>'))
LIMIT 10;
```

If the contract is in the dim but not the cube — **detection-bridge gap**; trigger a `--full-refresh` of the cube. Reuse universe-drift inventory methodology.

**Classification:** UNIVERSE DRIFT (rollout artifact). Self-resolves on next dim refresh + detection-bridge backfill.

#### §C — Operational (today-only NULL or low values)

**Trigger pattern:** today's values are NULL or 1-2 orders of magnitude smaller than yesterday's; yesterday + earlier all populate normally.

**Where it originates (in order of frequency):**
1. **Labeled-view pricing-join lag** — `vw_evm_token_transfers_labeled` joins `daily_token_prices_by_chain` (B-path). If the labeled view ran before today's prices landed, the cube's `transfer_volume_usd` will be NULL even though pricing exists in GOLD. Parity cube uses `coalesce(amount_usd, amount_native)` so it populates; nextgen and legacy NULL out.
2. **Partial-day data ingestion** — cube ran before the full day's labeled-view rows landed. tx_count will be small relative to baseline (e.g., USDT at 97k vs typical 700k).
3. **Watermark misalignment** — cube's incremental watermark advanced past upstream's actual data freshness.

**Diagnostic — confirm pricing is in GOLD:**
```sql
SELECT date, contract_address, price
FROM GOLD.COINGECKO_TOKEN_PRICES.DAILY_TOKEN_PRICES_BY_CHAIN
WHERE date = '<date>' AND chain = '<chain>'
  AND lower(contract_address) IN (lower('<contract_1>'), lower('<contract_2>'))
LIMIT 10;
```

**Diagnostic — confirm partial vs full day in cube:**
Compare tx_count today vs same DOW last week (or yesterday). If today < 30% of baseline at >50% of UTC day elapsed → partial.

**Classification:** OPERATIONAL TIMING. Not cutover-related. Self-resolving on next refresh.

#### §D — Pricing shape (A-vs-B-vs-C)

**Trigger pattern:** legacy has values, nextgen has different values, and prices in GOLD differ from prices upstream of legacy. Or: legacy has a value at `$1.00` (suspicious) while nextgen is NULL.

**Where it originates:**
- Legacy macro `waterfall_stablecoin_prices.sql` has 23-branch CASE + `else 1` fallback that emits $1 for unknown stablecoins. C-path (NEW gold) drops these correctly.
- Legacy uses A (waterfall) pricing; nextgen uses B (OLD gold) or C (NEW gold). Legacy overrides are missing from C until the override seed migration lands.

**Diagnostic:** Reuse the 3-way A-vs-B-vs-C diff template (compare A: legacy waterfall vs B: OLD gold vs C: NEW gold for each pair).

**Classification:** PRICING SHAPE. Owned by Bolton (gold semantic) + override seed migration sequence.

### Step 5 — Map ownership

| Driver | Owner | Why |
|---|---|---|
| `_all` / `_p2p` filter semantics | Peter (dbt) + Bolton (semantic ratify) | Filter is in compare-macro / cube; ratify direction is a definitional call |
| DAU / count overshoots (self-transfer, NULL-amount) | Peter | PR-ready fix; close existing self-transfer issue to land filter |
| Universe drift (dim coverage gap) | Peter (cube full-refresh) + Bolton (seed PR if needed) | Seed → silver → gold refresh chain |
| Late-arriving pricing-join | Peter | Watermark / refresh sequencing in labeled view |
| Pricing-shape (A-vs-B-vs-C) | Bolton (gold semantic) | `coingecko_price_overrides_seed.csv` + override migration sequence |
| QH UI status surfacing | Bolton (Lens UI) | Frontend / homepage strip rendering |

### Step 6 — Output

Produce two artifacts:

1. **Plan doc** written to a session-local scratch path (NOT a personal `~/farm-artemis-data/<name>/planning/` path — those don't exist on CI runners or other engineers' machines). Default location, in priority order:
   - `$TMPDIR/divergence-reports/<filename>` (most portable; cleaned on session end)
   - `./divergence-reports/<filename>` (relative to working dir; persistent if invoked from a repo checkout)
   - Stdout (if neither scratch dir is writable)

   Filename format: `<YYYY-MM-DD>-<short-pair-name>-divergence-<author>.md`.

   Emit the absolute resolved path in the Telegram reply / stdout so the invoker knows where to find it.

   Content:
   - TL;DR (1 paragraph per pair)
   - Empirical evidence per pair (5-day baseline + today's values from QH + underlying cube + pricing source)
   - Root-cause classification using §A-§D above
   - Recommended correction path with ownership
   - Empirical numbers inlined (do NOT cross-reference external planning docs that future readers won't have access to)

2. **Telegram + report-back** (if invoked via a Telegram-connected context) with:
   - Per-pair numbers (legacy / parity / nextgen / Δ%)
   - Root cause classification (§A/§B/§C/§D)
   - Recommended action + owner
   - Path to the written plan doc

For invocations outside Telegram (CI, other agents, local shell), emit the same content as stdout or a written-to-disk plan doc; skip the Telegram-specific reply.

## Reference example pattern

**Example empirical findings shape** (for reference — these numbers were derived from a USDe + USDT investigation but are reproducible with any contract pair):

- USDe NX +41% > LG (structural / §A — `contract_to_contract` heavy from Ethena mint/redeem + sUSDe staking; legacy drops these via `amount_usd > 0` filter)
- USDT NX +2% > LG (structural / §A — smaller delta because USDT is p2p-dominant)
- Both contracts on a recent date: legacy + nextgen USD = NULL despite pricing existing (operational / §C — labeled-view pricing-join lag; parity arm populated via COALESCE fallback)

**Ratify direction template:** ACCEPT NEW SEMANTIC + document on cube descriptions. Don't PORT-TO-LEGACY (would silently delete real protocol-internal flows).

## Standard reference docs (in-repo only)

The in-repo durable references for the legacy-vs-nextgen methodology context (per the durable-source-of-truth principle — self-contained, no external planning paths):

- `nextgen_dbt/documentation/metrics/pipeline_arms.md` — canonical 3-arm framework (legacy `_all` / `_p2p` / `_artemis` + nextgen `_raw` / `_scrubbed`)
- `nextgen_dbt/documentation/metrics/flavors/` — ratified `_raw` + `_scrubbed` flavor design (scrubbed.md + raw.md + migration_from_legacy.md + decisions_log.md)
- `nextgen_dbt/documentation/metrics/eoa_addresses_dependency.md` — canonical EOA-join verdict (lands in PR #4736; not yet on main as of this skill's merge)
- `nextgen_dbt/documentation/metrics/wallet_label_utilization_audit.md` — 8 wallet-dependent labels + Option C audit
- `nextgen_dbt/documentation/metrics/legacy_methodology/` — historical SQL archaeology for legacy `_all` arm filter set
- `nextgen_dbt/documentation/metrics/legacy_consumption_inventory.md` — empirical `_p2p`/`_artemis` consumption inventory + unwind effort
- `nextgen_dbt/documentation/metrics/INDEX.md` — engineering-team nav-pointer

## Operational notes

- **Warehouse:** always use `ANALYTICS_XL` for QH / METRICS.EVM joins. Never X_SMALL on these joins — query plans time out.
- **Read-only:** never run DML on QH / METRICS.EVM / GOLD. If a fix is required, dispatch via Lumbergh to the appropriate owner (Peter / Bolton / Samir).
- **Don't conclude "cutover broke X" without verifying via DDL inspection.** Post-cutover, QH reads from METRICS.EVM (new path). DDL via `GET_DDL('TABLE'|'VIEW', 'CORE.QUALITY_HUB.<name>')`.
- **Today vs baseline:** always pull at least 5 days of history (matches the §A structural-divergence trigger threshold). A single-day anomaly is operational; a multi-day pattern is structural.
- **Chain-parametric queries:** legacy fact tables follow the `fact_<chain>_stablecoin_metrics_<flavor>` pattern. Substitute the actual chain name; some newer chains may not have all flavors materialized.
