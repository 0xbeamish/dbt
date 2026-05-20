# Worked Example — XAUt Treasury Crosswalk Gap (Terminal e)

End-to-end walkthrough of one iteration. Demonstrates each phase's contribution + the artifacts produced at each handoff. Use this as the reference shape when running a fresh iteration on a different token.

The walkthrough uses the five persona names from default mode (`Investigator`, `Semantic-classifier`, `Author`, `Operator`, `Verifier`). The same five-step shape applies in multi-operator mode where each persona maps to the equivalent Lane in `multi-operator-mode.md`.

**Token:** XAUt (Tether Gold) — Ethereum — `0x68749665ff8d2d112fa859aa293f07a622782f38`
**Metric:** stablecoin_supply
**Terminal classification:** (e) — dimension-row gap

---

## Phase 1 — Identify the gap (Investigator)

**Pull from `agg_comparison_chain_contract_date`:**

| block_date | contract_address | legacy_value | nextgen_scrubbed_value | nextgen_raw_value | rel_diff_legacy_vs_scrubbed | status |
|---|---|---:|---:|---:|---:|---|
| 2026-05-18 | 0x68749665ff8d2d1...82f38 | $2,709M | $3,232M | $3,232M | **+16.2%** | **fail** |

**Population check** — 7/7 fail over the comparison window. Consistent failure pattern.

**Note:** `nextgen_scrubbed_value ≈ nextgen_raw_value` — the cube's `_scrubbed` flavor is NOT zeroing any balance for XAUt. The Phase 3 anti-join `is_circulating_for_this_token__scrubbed` evaluates `TRUE` for every XAUt holder. That signal points the trace toward the crosswalk dim (`gold_protocol_contracts_token_relationships`).

---

## Phase 2 — Trace upstream + classify (Semantic-classifier)

### Legacy path

```
LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver
  ← ez_ethereum_stablecoin_metrics_by_address_with_labels
      ← stablecoin_metrics_automatic_labels.sql (L12-39) — premint/bridge zeroing
          ← fact_ethereum_stablecoin_premint_addresses (zero XAUt entries)
          ← fact_ethereum_stablecoin_bridge_addresses (zero XAUt entries)
      ← fact_ethereum_stablecoin_balances
          ← stablecoin_balances.sql (recursive forward-fill)
              ← fact_ethereum_address_balances_by_token (Flipside source)
```

**Result:** legacy applies NO scrubbing to XAUt at the macro layer. Flipside's source data reports ~592,398 XAUt tokens (matches CoinGecko `circulating_supply`). Legacy passes this through → $2.71B.

### Nextgen path

```
agg_daily_evm_token_supply (the cube)
  ← vw_evm_address_balances_enriched (Phase 3 NOT EXISTS anti-join)
      Anti-join against gold_protocol_contracts_token_relationships:
        - relationship_type IN scrubbed_exclusion_relationship_types()
        - linked_token_address = '0x68749665...82f38' (XAUt)
        - linked_artemis_chain_id = ethereum's hash
      Crosswalk has ZERO rows matching this predicate → NOT EXISTS = TRUE for all addresses
      → is_circulating_for_this_token = true for every XAUt holder
  ← fact_evm_address_balances (Goldsky-derived balance from Transfer events)
```

**Result:** nextgen captures 707,747 XAUt tokens (all on-chain holders including the Tether treasury custodian at `0x5754284f345afc66a98fbb0a0afe71e0f007b949`). Since the crosswalk has 0 rows for XAUt, no scrubbing fires → `supply_usd_scrubbed = supply_usd_raw = $3.23B`.

### Empirical numbers at the raw-balance layer

| Layer | Legacy | Nextgen |
|---|---:|---:|
| Raw balance source | Flipside `fact_ethereum_address_balances_by_token` | Goldsky `fact_evm_address_balances` |
| Native total | ~592,398 XAUt | 707,747 XAUt |
| Top-holder address | (absent — Flipside excludes) | `0x5754284f...b949` holds 115,293 XAUt (verified via `GOLD.EVM.VW_ADDRESS_BALANCES_ENRICHED`) |

**Delta:** 115,349 XAUt (~$535M) — Tether's treasury custodian wallet. Goldsky's Transfer-derived balance model captures it; Flipside excludes it.

---

### Classify (walk the decision tree)

**Walk the decision tree (`decision-tree.md`):**

| Checkpoint | Outcome |
|---|---|
| (c) Explain delta driver | Raw balance source divergence (Goldsky vs Flipside) — Tether treasury captured by one but not the other. |
| (d) Logic gap? | **No.** Methodology is sound when both sides have matching exclusion entries (see USDT as the working precedent — both legacy + nextgen explicitly zero $14B of cross-chain bridge lockups). The methodology converges when configured. |
| (e) Dimension-row gap? | **Yes.** `protocol_contracts_token_relationships_seed.csv` has 0 XAUt rows. The Tether treasury address (`0x5754284f...`) is in the seed for USDT but NOT for XAUt. Need to add one row tagging the same address against the XAUt contract. |
| (f) Categorization gap? | **No.** The `relationship_type` enum already has `token_issuer_held` — the right value for "Tether's reserve/treasury custodian holding pre-issuance XAUt." Same value already used for the same address on USDT. No vocabulary extension needed. |

**Terminal:** (e) — dimension-row gap with no categorization extension required.

**Phase 2 flag:** `needs external research` — the recommended fix targets a specific treasury address. The address can be inferred from in-warehouse on-chain balance precedent, but the per-axis corroboration discipline (Researcher persona) ensures the choice is grounded in multiple independent sources before any seed row is authored.

**Handoff to Researcher** (Phase 2.5).

---

## Phase 2.5 — External artifact research (Researcher; conditional fire)

**Artifact needed:** Treasury custodian address that holds the ~115K un-released XAUt tokens on Ethereum, to add as a `token_issuer_held` row in the crosswalk seed.

### Source 1 — On-chain precedent (in-warehouse)

```sql
SELECT address, balance_native
FROM GOLD.EVM.VW_ADDRESS_BALANCES_ENRICHED
WHERE chain = 'ethereum'
  AND lower(contract_address) = '0x68749665ff8d2d112fa859aa293f07a622782f38'  -- XAUt
  AND block_date = current_date - 1
  AND is_circulating_for_this_token = true
ORDER BY balance_native DESC
LIMIT 5;
```

| address | balance_native |
|---|---:|
| `0x5754284f345afc66a98fbb0a0afe71e0f007b949` | **115,293** |
| `0x...` (next-largest holder) | 12,400 |
| ... | ... |

The top-balance holder accounts for 115,293 of the 115,349-token gap. **Magnitude check: strong match** (>99% of the gap explained by this single address).

### Source 2 — Codebase precedent (grep the seed files)

```bash
grep -n "0x5754284f" nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_token_relationships_seed.csv
```

Result: the same address `0x5754284f...b949` is already in the seed for USDT, tagged as `token_issuer_held` with the description "Tether multi-token treasury (USDT un-released supply)."

This is the strongest codebase signal — the same address has already been ratified by prior semantic review as Tether's multi-token treasury for one of its other issuances. Adding XAUt to the same address mirrors the existing pattern.

### Source 3 — External transparency (WebFetch)

```
WebFetch: https://tether.to/en/transparency/ (Tether's published attestation page)
```

Tether's monthly attestation letters list the custody bank + multi-sig wallets holding un-issued reserves. The address `0x5754284f...b949` appears as one of Tether's named on-chain custody wallets across multiple historical attestation periods, consistently described as the "Tether-issued tokens — un-released supply" wallet.

### Magnitude check + triangulation

| Axis | Source | Result |
|---|---|---|
| On-chain precedent | `GOLD.EVM.VW_ADDRESS_BALANCES_ENRICHED` | 115,293 XAUt at `0x5754284f...b949` (>99% of gap) |
| Codebase precedent | `protocol_contracts_token_relationships_seed.csv` | Same address already tagged `token_issuer_held` for USDT |
| External transparency | Tether attestation page | Same address listed as Tether's un-released-supply custody wallet |

All three sources converge on the same address. Triangulation is unambiguous.

**Recommended artifact:** `0x5754284f345afc66a98fbb0a0afe71e0f007b949`

**Caveats:** the remaining ~56-token shortfall (115,349 gap − 115,293 at this address = ~0.05% residual) is within reasonable tolerance for on-chain rounding / transfer-event interleaving. No additional addresses needed; if the residual were >5%, additional Researcher iteration would be warranted.

**Handoff to Author** with the artifact value + the three corroborating sources (to cite in PR body).

---

## Pause 1 — User ratify

Orchestrator surfaces:
- Terminal classification: (e) dim-row gap
- Recommended fix: add one row to `protocol_contracts_token_relationships_seed.csv` with the Researcher-recommended treasury address + `token_issuer_held` relationship_type
- Three corroborating sources (on-chain / codebase / external)
- Expected effect: anti-join fires for `0x5754284f...` on XAUt → `is_circulating_for_this_token = false` → `supply_usd_scrubbed` drops $3.23B → ~$2.71B → Quality Hub passes

User ratifies; orchestrator fires Phase 3.

**Decision recorded:** one row to `protocol_contracts_token_relationships_seed.csv`:
- `contract_address = 0x5754284f...b949` (Tether treasury, the holder)
- `linked_token_address = 0x68749665...82f38` (XAUt, the token being held)
- `relationship_type = token_issuer_held` (matches the existing USDT row's vocabulary)
- `active_from = 1970-01-01` (always-on; no expiration)

---

## Phase 3 — Apply fix (Author)

**PR shape:** one-row addition to `protocol_contracts_token_relationships_seed.csv`.

```csv
ethereum,0x5754284f345afc66a98fbb0a0afe71e0f007b949,ethereum,0x68749665ff8d2d112fa859aa293f07a622782f38,token_issuer_held,xaut_treasury_audit_2026q2,1970-01-01,,Tether Treasury (XAUt un-released supply)
```

**PR body required sections:**

1. Root cause (citing the investigator's deep-dive doc)
2. Change (the row + the schema interpretation)
3. Expected effect (anti-join fires → scrubbed drops from raw $3.23B to legacy ~$2.71B → Quality Hub passes)
4. Post-merge rebuild steps (the command sequence the Operator will execute)
5. Investigation docs (cross-references)

**Reviewers:** semantic (classifier's ratify already captured), mechanical (column-shape + accepted_values test).

**Merge:** doc-only PRs are auto-merge candidates per the repository's merge policy; seed PRs touching real data require human merge.

---

## Phase 4 — Re-mat (Operator, post user merge confirm at Pause 2)

Post-merge command sequence:

```bash
cd ~/dbt/nextgen_dbt
source ../syncenv

# Pre-auth Snowflake (the iteration loop can brush against the auth window)
snowsql -c artemis -q "SELECT 1;"

# Step 1 — Re-seed
dbt seed --select protocol_contracts_token_relationships_seed --target prod

# Step 2 — SCD2 regen (bronze → silver → gold)
dbt run --select +gold_protocol_contracts_token_relationships --target prod

# Step 3 — Re-mat the supply cube scoped to ETH + the XAUt contract
#         (other cubes — token_transfer_metrics, token_address_metrics, etc.
#          — don't read the crosswalk's anti-join for supply, so they don't need
#          to be re-mat'd for this fix. Verify cube dependency before scoping
#          differently in future iterations.)
dbt run --select agg_daily_evm_token_supply --target prod \
  --vars '{"only_run_chains": ["ethereum"],
           "fully_backfill_contracts": ["0x68749665ff8d2d112fa859aa293f07a622782f38"]}'

# Step 4 — Re-mat the Quality Hub SSOT (no contract var — pre_hook wipes today's snapshot
#         and re-emits over the freshly-rebuilt cubes via the auto-fresh
#         comparison views)
dbt run --select agg_comparison_chain_contract_date agg_comparison_chain_date \
                 agg_comparison_homepage agg_quality_hub_summary --target prod
```

**Per-step expected runtime + cost** (referenced from `nextgen_dbt/models/metrics/CLAUDE.md` slim-slice runbook):

| Step | Wall clock | Warehouse | Credits |
|---|---|---|---|
| 1. Re-seed | ~30s | `NEXT_GEN_XL` | <1 |
| 2. SCD2 regen (+gold_dim) | ~2–3 min | `NEXT_GEN_XL` | <1 |
| 3. Supply cube re-mat (ETH-scoped, contract-scoped) | ~3–5 min | `NEXTGEN_EVM_LARGE` | 2–5 |
| 4. Quality Hub SSOT + rollups | ~3–5 min | `NEXTGEN_EVM_XL` | 1–2 |
| **Total** | **~10–15 min** | | **~5–10 credits** |

This is leaner than the full slim-slice (15–20 min, 10–20 credits) because only one cube needs re-mat (supply), not the full 6-cube set.

**Handoff to Verifier** with the run report + the (chain, contract, metric, run_date) tuple.

---

## Phase 5 — Verify (Verifier)

**Re-query `agg_comparison_chain_contract_date`:**

```sql
SELECT block_date,
       legacy_value, nextgen_scrubbed_value, nextgen_raw_value,
       rel_diff_legacy_vs_scrubbed, status_legacy_vs_scrubbed
FROM CORE.QUALITY_HUB.AGG_COMPARISON_CHAIN_CONTRACT_DATE
WHERE chain = 'ethereum'
  AND contract_address = '0x68749665ff8d2d112fa859aa293f07a622782f38'
  AND metric = 'stablecoin_supply'
  AND run_date = '2026-05-19'  -- post-mat run_date captured in the Operator's Phase 4 run report
ORDER BY block_date DESC LIMIT 10;
```

The anchor on a literal `run_date` (not `MAX(run_date)`) is deliberate. See `phases/verifier.md`'s anti-patterns: `MAX(run_date)` can return either a pre-fix snapshot (if the SSOT regen failed silently) or an unrelated post-fix snapshot (a sibling iteration's regen). Filtering on the operator's captured `run_date` value ensures we're reading the SSOT state THIS iteration produced.

**Expected post-fix:**

| block_date | legacy_value | nextgen_scrubbed_value | rel_diff_legacy_vs_scrubbed | status |
|---|---:|---:|---:|---|
| (recent) | ~$2,709M | ~$2,710M (raw $3,232M) | <1% | **pass** |

**Sibling-contract regression check** — re-query for USDT (the working precedent that uses the same `0x5754284f` address as its existing crosswalk entry). Expected: USDT continues to pass (no regression).

**Verification artifact:** a short note in the iteration's tracking doc (or PR comment) with the post-fix table + a "pass" verdict. Iteration closes.

---

## What worked + what could be improved (retrospective)

### What worked

- **Empirical-floor discipline in Phase 2.** The Goldsky-vs-Flipside divergence wasn't visible from the macro source alone; only the side-by-side row-count comparison made it concrete. The trace explicitly cited "115,349 XAUt tokens ~$536M" — the magnitude of the gap matched the alert's +16.2%, which was the confirmation that the trace landed at the right layer.
- **Sibling-contract reasoning at Phase 3.** USDT was used as the working precedent ("both systems explicitly scrub the same USDT addresses; convergence is configured, not coincidental"). That argued by counterexample that the methodology IS sound when configured — pointing the fix at configuration (dim row) rather than logic (macro / cube).
- **Existing vocabulary fit.** The `token_issuer_held` enum value already existed and was used for the exact same address on USDT. No vocabulary extension needed → kept the iteration in checkpoint (e) and avoided the heavyweight (f.2) path.
- **Slim-slice operator's narrow scope.** Only the supply cube was re-mat'd, not the full 6-cube set. The reason: this fix touches the anti-join in `vw_evm_address_balances_enriched`, which is read by `agg_daily_evm_token_supply` but not by the transfer-metrics cubes. Narrow scope = faster re-mat = faster iteration.

### What could be improved

- **The trace's "no scrubbing configured" conclusion at Phase 2 could have been arrived at more directly** with an explicit query against `gold_protocol_contracts_token_relationships` filtered on `linked_token_address = '0x68749665...'`. The investigator inferred it from the +16.2% delta + the absence of premint/bridge addresses in the legacy tables; a direct crosswalk query would have shaved the trace by 20–30 min.

  **Recommendation:** add a "crosswalk membership check" as a standard Phase 2 query for any supply-side gap. One-line addition to `decision-tree.md` checkpoint (b).

- **The cube-scoping decision in Phase 4b was implicit.** The operator decided to re-mat only `agg_daily_evm_token_supply` based on dependency knowledge; the PR body listed the full 6-cube command but the operator narrowed it. That's fine for an experienced operator but risks under-scoping for a newer one (e.g. missing the holder_count cube if it also reads the anti-join).

  **Recommendation:** the seed-PR author should list the SPECIFIC cubes that need re-mat in the PR body, derived from a dependency check on the modified dim. Avoids operator-side judgment under-scoping.

- **Verification cycle wasn't gated on `run_date` advancing.** A Verifier could read the SSOT pre-cube-completion and see the pre-fix state, incorrectly marking the iteration as failed.

  **Recommendation:** standardize the verifier query to filter `run_date = (SELECT MAX(run_date) FROM ...)` AND assert `run_date >= '<post-cube-completion-date>'` before declaring verdict.

- **Pricing-side overlay flagged but not deeply traced.** The deep-dive surfaced a secondary anomaly (2026-05-19 ~21% USD step-down on both XAUt and USDT due to a partial-day gold-price observation). It was correctly flagged as out-of-scope (separate from the crosswalk fix), but the iteration loop should record it as a separate iteration entry for someone to pick up — otherwise it can fall through the cracks.

  **Recommendation:** when Phase 2 surfaces a secondary anomaly, file it as a separate iteration in the batch queue before closing the primary iteration. Don't let the parent fix's "pass" verdict mask the unresolved sub-issue.

---

## Cross-references

- `SKILL.md` — orchestrator + design picks
- `decision-tree.md` — the seven checkpoints + sub-step details
- `multi-operator-mode.md` — lane responsibilities + handoffs (secondary mode)
- `phases/*.md` — per-phase sub-prompts (default subagent mode)
- `nextgen_dbt/models/metrics/CLAUDE.md` — slim-slice runbook (Phase 4b command sequence detail)
- `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md` — `relationship_type` vocabulary + governance protocol
