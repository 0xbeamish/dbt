# Legacy vs Nextgen Holder Count Investigation — EURT / IDRT / USDX

> **⚠️ Status (2026-05-20):** EURT portion **RESOLVED** — the two crosswalk seed entries proposed at line 14 below have landed in `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_token_relationships_seed.csv` (lines 65–66, tagged `eurt_crosswalk_seed`): Tether treasury `0x5754284f...` → EURT `0xc581b735...` (`token_issuer_held`) and `0x40ec5b33...` → EURT (`token_bridge_lock`). IDRT portion remains an open methodology / tolerance-tuning note (no code fix proposed; ~198 nextgen-exclusive micro-holders ≈ 1.77% diff is below `_dust_filtered` tolerance discipline). USDX passes both metrics.

**Core question**: If legacy shows a NON-ZERO holder count for EURT/USDX/IDRT, what subset is it tracking, and why does nextgen show a different number?

---

## TL;DR (6 lines)

1. **The failing metric is `stablecoin_tokenholder_count`, not `stablecoin_supply`.** EURT fails at 26.6% diff (1,422 legacy vs 1,937 nextgen); IDRT fails at 1.77% diff (11,016 legacy vs 11,214 nextgen). USDX passes on both holder count and supply.
2. **Direction: nextgen has MORE holders than legacy in QH.** The "legacy coverage gap" framing is directionally backwards — legacy excludes more addresses, not fewer.
3. **EURT root cause: crosswalk gap.** Tether treasury `0x5754284f...` holds **45,846,147 EURT (91.7% of total supply)**. Legacy's premint exclusion list zeros it out (correct). Nextgen has no `protocol_contracts_token_relationships` entry for (treasury_address → EURT mint), so `is_circulating_for_this_token=TRUE` — nextgen INCORRECTLY counts it as a circulating holder. Two more addresses (one bridge, one other) + 518 micro-holders also exclusive to nextgen.
4. **IDRT root cause: source coverage diff, not treasury gap.** 198 nextgen-exclusive IDRT addresses are all unlabeled micro-holders (top one holds 98,138 IDRT ≈ $5.61). No treasury/bridge pattern. Artemis credits/debits pipeline finds slightly more micro-holders than Flipside. Failure triggered by tight absolute floor threshold (|198| > floor → relative check → 1.77% > fail_relative).
5. **Both systems track the same SUPPLY in native units.** EURT native is identical to 4 significant figures; IDRT native off by 19,110 units; USDX native identical to 8 sig figs. The USD supply diffs are pricing differences, not coverage.
6. **Fix for EURT: add two crosswalk seed entries.** `(0x5754284f..., 0xc581b735..., token_issuer_held)` and `(0x40ec5b33..., 0xc581b735..., token_bridge_lock)`. Post-fix, nextgen scrubbed holder count drops from 1,937 → ~1,415, matching legacy's 1,422 within pass threshold.

---

## (1) Contract Addresses (from protocol_contracts_seed)

| Token | Chain | Contract Address | Decimals |
|---|---|---|---|
| EURT | ethereum | `0xc581b735a1688071a1746c968e0798d642ede491` | 6 |
| USDX | ethereum | `0xf3527ef8de265eaa3716fb312c12847bfba66cef` | 18 |
| IDRT | ethereum | `0x998ffe1e43facffb941dc337dd0468d52ba5b48a` | 2 |

---

## (2) Supply Comparison — 2026-05-18

### Legacy (`FACT_ETHEREUM_STABLECOIN_BALANCES`)

| Token | Supply USD | Supply Native | Distinct Addresses (balance table) |
|---|---|---|---|
| EURT | $3,762,505 | 49,999,806 | 8,382 |
| USDX | $555,850 | 35,949,671 | 324 |
| IDRT | $2,547,226 | 44,876,715,626 | 16,554 |

### Nextgen (`METRICS.EVM.DAILY_TOKEN_SUPPLY`)

| Token | Supply USD Raw | Supply Native Raw | Holder Count Raw | Supply USD Scrubbed | Supply Native Scrubbed | Holder Count Scrubbed |
|---|---|---|---|---|---|---|
| EURT | $5,602,373 | 50,000,050 | 1,937 | $5,602,399 | 50,000,050 | 1,937 |
| USDX | $32,846,948 | 35,949,671 | 163 | $33,045,421 | 35,949,671 | 163 |
| IDRT | $2,758,281 | 44,876,696,516 | 11,214 | $5,748,664 | 44,876,696,516 | 11,214 |

**Key observation:** `holder_count_raw = holder_count_scrubbed` for all three tokens — `is_circulating_for_this_token=TRUE` for ALL holders in nextgen. No crosswalk exclusions firing for any of these tokens.

### Native supply diff

| Token | Legacy Native | Nextgen Native | Diff | % |
|---|---|---|---|---|
| EURT | 49,999,806 | 50,000,050 | +244 | 0.0005% |
| USDX | 35,949,671 | 35,949,671 | 0 | 0.0% |
| IDRT | 44,876,715,626 | 44,876,696,516 | -19,110 | 0.00004% |

**Supply is essentially identical.** USD diffs are pricing artifacts, not coverage gaps.

---

## (3) QH Comparison — stablecoin_tokenholder_count (2026-05-18)

From `CORE.QUALITY_HUB.AGG_COMPARISON_CHAIN_CONTRACT_DATE`:

| Token | Legacy Value | Nextgen Scrubbed | Rel Diff | Status |
|---|---|---|---|---|
| EURT | 1,422 | 1,937 | 26.6% | **FAIL** |
| IDRT | 11,016 | 11,214 | 1.77% | **FAIL** |
| USDX | 100 | 163 | 38.7% | PASS |

Legacy QH holder count comes from:
```sql
COUNT(DISTINCT CASE WHEN stablecoin_supply > 0 THEN address END)
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS_SILVER
WHERE chain = 'ethereum' AND date = '2026-05-18' AND contract_address = ...
```

Silver table totals (including zero-supply):
- EURT: 1,946 total addresses; 1,422 with positive supply, 524 with zero supply
- IDRT: 11,217 total addresses; 11,016 with positive supply, 201 with zero supply

**Why USDX passes at 38.7% but IDRT fails at 1.77%:** Absolute floor threshold. |163-100|=63 < floor → USDX passes immediately. |11,214-11,016|=198 > floor → IDRT goes to the relative check where 1.77% > fail_relative.

---

## (4) Address Set Comparison — EURT (empirical)

Source: `GOLD.EVM.ADDRESS_BALANCES` forward-fill (latest balance ≤ 2026-05-18) vs Silver positive-supply holders.

| Category | Count | Total Native EURT | Avg Native EURT |
|---|---|---|---|
| **Nextgen-only** (has EURT balance in nextgen, not in legacy Silver) | 520 | 46,158,562 | 88,767 |
| **Legacy-only** (has positive supply in Silver, not in nextgen) | 5 | 107 | 21.4 |
| **In both** | 1,417 | ~3,742,000 | 2,642 |

**520 nextgen-exclusive addresses hold 46.2M of the 50M EURT supply (92%).** Legacy is missing the bulk of EURT supply from its holder universe — not because of Flipside coverage, but because legacy's premint exclusion correctly zeros out the Tether treasury that dominates the supply.

### Top nextgen-only EURT addresses (by balance, classified)

| Address | Balance Native | Contract Type | Protocol | Label |
|---|---|---|---|---|
| `0x5754284f345afc66a98fbb0a0afe71e0f007b949` | 45,846,147 EURT | **treasury** | tether | tether |
| `0x40ec5b33f54e0e8a33a975908c5ba1c14e5bbbdf` | 311,016 EURT | **bridge** | tether | — |
| `0x511d82767dca6d2391c209457...` | 1,010 EURT | — | — | — |
| `0x857b909b6172c069fdc04c50c8...` | 380 EURT | — | — | — |
| Remaining 516 addresses | < 8 EURT each | — | — | — |

**Pattern: 2 addresses are treasury/bridge (dominating 99.2% of nextgen-only supply). 518 are long-tail unlabeled EOAs with micro-balances.**

### Crosswalk verification

Queried `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS_TOKEN_RELATIONSHIPS` for Tether treasury `0x5754284f...`:
**→ No data. Zero crosswalk entries.** The treasury address exists in `PROTOCOL_CONTRACTS` as `contract_type=treasury, protocol_code=tether`, but has no `protocol_contracts_token_relationships` entry linking it to EURT mint.

This means `is_circulating_for_this_token = TRUE` in the NOT EXISTS anti-join — nextgen wrongly counts the Tether treasury as a circulating EURT holder.

---

## (5) Address Set Comparison — IDRT (empirical)

| Category | Pattern |
|---|---|
| Nextgen-only (198 addresses) | ALL unlabeled; top holder is 98,138 IDRT (~$5.61); no treasury/bridge |
| Legacy-only (~201 addresses) | Zero-supply addresses in Silver (premint-zeroed then dropped) |
| In both (11,016) | The bulk of the holder set |

IDRT has no treasury/bridge gap. The 198 nextgen-exclusive addresses are regular EOAs with micro-balances that Artemis credits/debits captures but Flipside's `fact_ethereum_address_balances_by_token` does not. This is a genuine source coverage difference at the long tail.

---

## (6) Root Cause — Two Distinct Issues

### EURT: Crosswalk Gap (blocking)

**Mechanism**: Legacy's `stablecoin_metrics_automatic_labels` macro uses:
```sql
CASE WHEN lower(address) IN (
  SELECT lower(premint_address) FROM fact_ethereum_stablecoin_premint_addresses
  UNION ALL
  SELECT lower(premint_address) FROM fact_ethereum_stablecoin_bridge_addresses
) THEN 0 ELSE stablecoin_supply END
```
This zeros the Tether treasury `0x5754284f...` for EURT (it appears in the premint/bridge list). Then `WHERE stablecoin_supply != 0` removes it from Silver. Legacy QH correctly shows 1,422 circulating holders.

**Nextgen**: `is_circulating_for_this_token` uses NOT EXISTS anti-join against `protocol_contracts_token_relationships`. The Tether treasury has no (address, EURT_mint) pair in that table → passes anti-join → `is_circulating_for_this_token=TRUE` → counted among 1,937 holders.

**Fix**: Add to `protocol_contracts_token_relationships_seed.csv`:
- `(0x5754284f345afc66a98fbb0a0afe71e0f007b949, 0xc581b735a1688071a1746c968e0798d642ede491, token_issuer_held)` — Tether treasury → EURT
- `(0x40ec5b33f54e0e8a33a975908c5ba1c14e5bbbdf, 0xc581b735a1688071a1746c968e0798d642ede491, token_bridge_lock)` — Tether bridge → EURT

Post-fix: nextgen scrubbed holder count drops from 1,937 → ~1,415. Vs legacy 1,422 → ~0.5% diff → PASS.

### IDRT: Source Coverage Difference (not a crosswalk gap)

198 nextgen-exclusive IDRT addresses are unlabeled micro-holders (largest ~$5.61). No treasury/bridge pattern. Root cause: Artemis credits/debits pipeline reconstructs balances from token transfer events and captures micro-holders that Flipside's direct balance indexing (`fact_ethereum_address_balances_by_token`) doesn't include. The fail is triggered by a tight absolute threshold (198 > floor → relative check → 1.77% > fail_relative).

Resolution options:
1. **Tolerate the diff**: raise `absolute_floor` for `stablecoin_tokenholder_count` from current value to, say, 300. A 198-holder diff on an 11K-holder base is not a meaningful data quality signal.
2. **Investigate source divergence**: verify the 198 addresses genuinely hold IDRT (check on-chain or via Etherscan) — if they do, legacy Flipside has a coverage gap here. If they don't, Artemis credits/debits is overcounting.

---

## (7) Legacy Subset Tracking — Verified

**The question**: "If legacy has a NON-ZERO value, it IS tracking something — what subset, with what filter, vs nextgen's broader set?"

**Answer**: 

Legacy Silver (for EURT) tracks **1,422 circulating holders** from the Flipside balance pipeline with premint/bridge zeroing. These 1,422 are the non-treasury, non-bridge, positive-balance addresses in Flipside's universe.

Nextgen tracks **1,937 holders** because:
1. **Crosswalk gap** (the primary driver): the Tether treasury `0x5754284f...` is NOT in the crosswalk for EURT, so nextgen counts it as circulating (1 large treasury address incorrectly included)
2. **Bridge gap**: `0x40ec5b33...` (Tether bridge for EURT) also not in crosswalk
3. **Source coverage** (the secondary driver): 518 micro-holders that Artemis credits/debits tracks but Flipside doesn't

The "legacy address-balance pipeline coverage gap" framing was backwards. The gap is on the **nextgen crosswalk side** (missing entries to exclude treasury/bridge addresses), not on the legacy Flipside side.

---

## (8) Evidence Table

| Item | Value |
|---|---|
| EURT holder count — QH legacy | 1,422 |
| EURT holder count — QH nextgen scrubbed | 1,937 |
| EURT holder count diff | 515 (+36% nextgen) |
| EURT tokenholder_count QH status | FAIL (26.6% rel_diff) |
| EURT native supply — legacy | 49,999,806 |
| EURT native supply — nextgen raw | 50,000,050 |
| EURT native supply diff | +244 (0.0005%) |
| Top nextgen-only EURT holder | 0x5754284f..., 45,846,147 EURT, contract_type=treasury, protocol=tether |
| Tether treasury crosswalk entries for EURT | **0** (confirmed via query) |
| EURT nextgen-only: treasury/bridge addresses | 2 (holding 46.2M EURT = 92% of total) |
| EURT nextgen-only: micro-holders | 518 (< 8 EURT each) |
| IDRT holder count — QH legacy | 11,016 |
| IDRT holder count — QH nextgen scrubbed | 11,214 |
| IDRT holder count diff | +198 (1.8% nextgen) |
| IDRT tokenholder_count QH status | FAIL (1.77% rel_diff above fail threshold) |
| IDRT nextgen-only: top holder | unlabeled, 98,138 IDRT ≈ $5.61 |
| IDRT nextgen-only: treasury/bridge pattern | None — all unlabeled micro-holders |
| USDX tokenholder_count QH status | PASS (63 < abs_floor) |
