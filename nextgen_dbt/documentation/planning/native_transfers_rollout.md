# Native Transfers Rollout Plan

**Status:** Approved design, not yet executed.
**Scope:** Roll out `fact_evm_native_transfers` to the 12 remaining EVM chains that had a legacy native-transfers model. For 11 of those chains, enable the `'traces'` fact type first so native transfers uses the `trace` source (legacy parity). One chain (tron) has no traces and uses the `tx_value` fallback.
**Architectural posture:** Preserve the single-unified-table pattern — traces flow into `GOLD.EVM.FACT_TRACES` via `enabled_facts` like every other fact type, and `fact_evm_native_transfers` reads from that one table. No per-model branching.

---

## Executive summary

- **12 chains** in scope (B1 + B2 + B3 + B4 buckets below). 11 require the full two-step sequence (enable traces → enable native transfers); tron requires only the native-transfers step.
- **~52 TB** added to `GOLD.EVM.FACT_TRACES` at full rollout, dominated by base (19.4 TB) and polygon (14.2 TB). Remaining 9 chains total ~18 TB.
- **Order:** strictly smallest-first by trace size. Smallest proving run (hyperevm, 175 GB) lands first; tron runs last since it's the only `tx_value`-only chain.
- **Tooling:** existing skills only. Each chain is one invocation: `/onboard-nextgen-chain <chain> --from 8` (or `--from "native transfers"` for tron). No new skills to build.
- **Validation per bucket:** B1 (6 chains) gets full legacy P2P parity checks (±10% daily volume); B2 (5 chains) gets volume/count checks (±20%); B3 (tron) gets approximate parity (±30%, source differs); B4 (sei) same as B2.

---

## Scope & architectural decisions

**In scope** (chains with a legacy native-transfers artifact):

| Bucket | Legacy artifact | Chains | Traces path |
|---|---|---|---|
| **B1** — full P2P parity | `fact_*_p2p_native_transfers.sql` | ethereum ✅, arbitrum, avalanche, base, optimism, polygon | `trace` |
| **B2** — volume/count parity | `fact_*_native_token_transfers.sql` | celo, hyperevm, kaia, plasma, sonic | `trace` |
| **B3** — P2P parity, no traces available | `fact_tron_p2p_native_transfers.sql` | tron | `tx_value` |
| **B4** — non-standard legacy naming | `fact_sei_evm_native_transfers.sql` | sei | `trace` |

Ethereum ✅ is already enabled. 12 chains remain to roll out.

**Out of scope for this workstream** (no legacy artifact to validate against): abstract, berachain, codex, ink, linea, monad, plume, soneium, stable, tempo, unichain, worldchain, zksync. These are addressed as a follow-up after the legacy-covered chains are validated.

**Architectural decisions recorded during design:**

1. **Traces unified via `enabled_facts`.** When a chain needs traces for native transfers, it is added to `enabled_facts = [..., 'traces']` in `evm_chains_config.sql`. This materializes the chain's Bronze data into `GOLD.EVM.FACT_TRACES` via the `build_evm_union_all_sql('traces', ...)` macro — the same pattern as every other EVM fact type. Consequence: ~52 TB of additional materialized data across 11 chains. Trade-off chosen over an inline-union-in-native-transfers approach because single source, single detection path, and consistent consumer pattern outweigh the storage cost.

2. **No per-model source branching.** `fact_evm_native_transfers` continues to read `{{ ref("fact_evm_traces") }}` for the `trace` branch and `{{ ref("fact_evm_transactions") }}` for the `tx_value` branch. The per-chain decision (which branch fires) is entirely encoded in `enabled_facts` — the model itself is unchanged by this rollout.

3. **`amount_native` ignored in parity.** Per the existing `project_amount_native_decimal_difference` memory: nextgen uses CoinGecko-sourced decimals, legacy uses Flipside — systematic divergence is expected. Parity compares `amount_raw` only.

4. **Tron uses `tx_value` fallback permanently** (for now). No traces provider exists for tron in the nextgen pipeline. Legacy tron P2P uses Flipside trace data, so parity is approximate; a ±30% band reflects that.

---

## Reference: nextgen ↔ legacy index

One row per EVM chain in `evm_chains_config()`. Shows the nextgen filter predicate, whether traces are available/enabled for that chain, and the legacy model(s) that cover native transfers (if any).

**Nextgen table (all chains):** `GOLD.EVM.NATIVE_TRANSFERS` (alias of `CORE.EVM.NATIVE_TRANSFERS`)
**Nextgen labeled view:** `GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED`
**Filter predicate for a single chain:** `WHERE chain = '<chain>'`

**Source columns (`native_transfer_source`):**
- `trace` — row sourced from `fact_evm_traces` (chain must have `'traces'` in `enabled_facts`)
- `tx_value` — row sourced from `fact_evm_transactions.value` (fallback for chains without traces enabled)
- `gas_fee` — row sourced from `fact_evm_transactions` gas spend (applied to every chain)

Only one of {`trace`, `tx_value`} fires per chain — the native transfers model explicitly excludes trace-enabled chains from the `tx_value` CTE to avoid double-counting.

**Rollout gate:** `native_transfers_enabled_chains()` in `macros/config/evm_chains_config.sql`. Currently `['ethereum']`.

| Chain | Traces available | Traces enabled | Native transfers source today | Legacy P2P model | Legacy native token transfers | Other legacy native |
|---|---|---|---|---|---|---|
| abstract | no | no | `tx_value` + `gas_fee` | — | — | — |
| arbitrum | yes | no | `tx_value` + `gas_fee` | `models/staging/arbitrum/fact_arbitrum_p2p_native_transfers.sql` | — | — |
| avalanche | yes | no | `tx_value` + `gas_fee` | `models/staging/avalanche/fact_avalanche_p2p_native_transfers.sql` | — | — |
| base | yes | no | `tx_value` + `gas_fee` | `models/staging/base/fact_base_p2p_native_transfers.sql` | `models/staging/base/fact_base_native_token_transfers.sql` | — |
| berachain | no | no | `tx_value` + `gas_fee` | — | — | — |
| bsc | yes | no | `tx_value` + `gas_fee` | — | `models/staging/bsc/fact_bsc_native_token_transfers.sql` | — |
| celo | yes | no | `tx_value` + `gas_fee` | — | `models/staging/celo/fact_celo_native_token_transfers.sql` | — |
| codex | yes | no | `tx_value` + `gas_fee` | — | — | — |
| ethereum | yes | **yes** | `trace` + `gas_fee` ✅ enabled | `models/staging/ethereum/fact_ethereum_p2p_native_transfers.sql` | `models/staging/ethereum/fact_ethereum_native_token_transfers.sql` | — |
| gnosis | — (stub) | — | — (not in unified tables) | — | — | — |
| hyperevm | yes | no | `tx_value` + `gas_fee` | — | `models/staging/hyperevm/fact_hyperevm_native_token_transfers.sql` | — |
| ink | yes | no | `tx_value` + `gas_fee` | — | — | — |
| kaia | yes | no | `tx_value` + `gas_fee` | — | `models/staging/kaia/fact_kaia_native_token_transfers.sql` | — |
| linea | yes | **yes** | `trace` + `gas_fee` (not yet in rollout gate) | — | — | — |
| monad | yes | no | `tx_value` + `gas_fee` | — | — | — |
| optimism | yes | no | `tx_value` + `gas_fee` | `models/staging/optimism/fact_optimism_p2p_native_transfers.sql` | — | `models/staging/optimism/fact_optimism_native_transfers.sql` |
| plasma | yes | no | `tx_value` + `gas_fee` | — | `models/staging/plasma/fact_plasma_native_token_transfers.sql` | — |
| plume | no | no | `tx_value` + `gas_fee` | — | — | — |
| polygon | yes | no | `tx_value` + `gas_fee` | `models/staging/polygon/fact_polygon_p2p_native_transfers.sql` | — | — |
| sei | yes | no | `tx_value` + `gas_fee` | — | — | `models/staging/sei/fact_sei_evm_native_transfers.sql` |
| soneium | no | no | `tx_value` + `gas_fee` | — | — | — |
| sonic | yes | no | `tx_value` + `gas_fee` | — | `models/staging/sonic/fact_sonic_native_token_transfers.sql` | — |
| stable | no | no | `tx_value` + `gas_fee` | — | — | — |
| tempo | no | no | `tx_value` + `gas_fee` | — | — | — |
| tron | no | no | `tx_value` + `gas_fee` | `models/staging/tron/fact_tron_p2p_native_transfers.sql` | — | — |
| unichain | yes | no | `tx_value` + `gas_fee` | — | — | — |
| worldchain | yes | no | `tx_value` + `gas_fee` | — | — | — |
| zksync | yes | no | `tx_value` + `gas_fee` | — | — | — |

---

## Reference: per-chain traces sizing

Source: `SNOWFLAKE.ACCOUNT_USAGE.TABLES` on `BRONZE.<CHAIN>.FACT_TRACES` as of 2026-04-22. `BRONZE.<CHAIN>.FACT_TRACES` is what `GOLD.<CHAIN>.FACT_TRACES` reads (Gold is a view; Bronze is the physical store). When a chain is added to `enabled_facts = ['traces']`, `GOLD.EVM.FACT_TRACES` absorbs a copy of that data via UNION ALL + incremental materialization.

**Current `GOLD.EVM.FACT_TRACES`:** 17.2B rows / 2.8 TB (ethereum + linea only)

| Bucket | Chain | Rows | Size |
|---|---|---:|---:|
| — | ethereum (enabled) | 16,900,015,047 | 3,055 GB |
| — | linea (enabled) | 293,563,147 | 57 GB |
| B1 | base | 143,827,293,687 | 19,431 GB |
| B1 | polygon | 91,228,869,099 | 14,206 GB |
| B1 | optimism | 55,479,949,431 | 5,968 GB |
| B1 | arbitrum | 40,479,567,918 | 5,449 GB |
| B1 | avalanche | 11,485,853,476 | 1,418 GB |
| B2 | kaia | 25,682,469,712 | 2,085 GB |
| B2 | celo | 21,656,573,570 | 1,437 GB |
| B2 | plasma | 17,181,057,578 | 1,011 GB |
| B2 | sonic | 7,612,283,862 | 622 GB |
| B2 | hyperevm | 2,297,510,783 | 175 GB |
| B3 | tron | N/A (no traces) | — |
| B4 | sei | 5,597,639,439 | 516 GB |

**Totals to add to `GOLD.EVM.FACT_TRACES` if all B1/B2/B4 chains are enabled:**
- Rows: ~422.5B (≈ 25× current fact_evm_traces row count)
- Size: ~52.3 TB (≈ 19× current fact_evm_traces size)

**Context:** the biggest unified table today is `GOLD.EVM.DECODED_EVENTS` at 166B rows / 22.7 TB (all 26 chains). The fully-rolled-out `fact_evm_traces` would be ~2.5× bigger than decoded_events. Base alone (19.4 TB) is bigger than all of decoded_events. Base + polygon together are 64% of the data to add.

---

## Rollout order

Strictly smallest-first by Bronze trace size. Tron is placed last because it's the only `tx_value`-only step (different workflow) and parity is approximate.

| Step | Chain | Bucket | Bronze trace size | Trace rows | Cumulative added | Legacy parity target |
|---:|---|---|---:|---:|---:|---|
| 1 | hyperevm | B2 | 175 GB | 2.3 B | 175 GB | volume/count vs `fact_hyperevm_native_token_transfers` |
| 2 | sei | B4 | 516 GB | 5.6 B | 691 GB | volume/count vs `fact_sei_evm_native_transfers` |
| 3 | sonic | B2 | 622 GB | 7.6 B | 1.3 TB | volume/count vs `fact_sonic_native_token_transfers` |
| 4 | plasma | B2 | 1.0 TB | 17.2 B | 2.3 TB | volume/count vs `fact_plasma_native_token_transfers` |
| 5 | avalanche | B1 | 1.4 TB | 11.5 B | 3.7 TB | **full P2P parity** vs `fact_avalanche_p2p_native_transfers` |
| 6 | celo | B2 | 1.4 TB | 21.7 B | 5.1 TB | volume/count vs `fact_celo_native_token_transfers` |
| 7 | kaia | B2 | 2.1 TB | 25.7 B | 7.2 TB | volume/count vs `fact_kaia_native_token_transfers` |
| 8 | arbitrum | B1 | 5.4 TB | 40.5 B | 12.6 TB | **full P2P parity** vs `fact_arbitrum_p2p_native_transfers` |
| 9 | optimism | B1 | 6.0 TB | 55.5 B | 18.6 TB | **full P2P parity** vs `fact_optimism_p2p_native_transfers` |
| 10 | polygon | B1 | 14.2 TB | 91.2 B | 32.8 TB | **full P2P parity** vs `fact_polygon_p2p_native_transfers` |
| 11 | base | B1 | 19.4 TB | 143.8 B | 52.2 TB | **full P2P parity** vs `fact_base_p2p_native_transfers` |
| 12 | tron | B3 | — (no traces) | — | 52.2 TB | approximate P2P vs `fact_tron_p2p_native_transfers` |

Each step is an independent PR cycle (config change + materialization + validation). Steps 1–4 establish confidence cheaply (all <1 TB incremental cost). Step 5 is the first B1 chain — legacy parity tested for the first time. Steps 10–11 are the expensive runs and should be scheduled during low-contention hours.

---

## Per-chain workflow

### Chains 1–11 (trace-enabled path)

Each chain runs through the standard onboarding orchestrator starting at Stage 8:

```bash
/onboard-nextgen-chain <chain> --from 8
```

The orchestrator executes:

| Stage | Skill | Action |
|---:|---|---|
| 8 | `/configure-chain-for-combined-evm <chain> traces` | Adds `'traces'` to `enabled_facts` in `evm_chains_config.sql`. Preflight verifies `GOLD.<CHAIN>.FACT_TRACES` has rows. |
| 9 | `/materialize-combined-evm-for-chain <chain> traces` | Runs `fact_evm_traces` — cold-start full backfill for the chain via `build_evm_union_all_sql`. This is the expensive step. |
| 10 | `/validate-combined-evm-for-chain <chain>` | Row-count comparison: `GOLD.EVM.FACT_TRACES` rows for chain vs `BRONZE.<CHAIN>.FACT_TRACES`. Within 1% delta. |
| 11–17 | (auto-skip) | decoded_events, token_transfers, address_balances already DONE for all 11 chains. |
| 18 | `/configure-native-transfers-for-chain <chain>` | Appends `<chain>` to `native_transfers_enabled_chains()`. Preflight confirms `'traces'` now in `enabled_facts` → expects `trace` + `gas_fee` sources. |
| 19 | `/materialize-native-transfers-for-chain <chain>` | Runs `fact_evm_native_transfers` with `only_run_chains=[<chain>]` + `fully_backfill_chains=[<chain>]` for full-history bootstrap. |
| 20 | `/validate-native-transfers-for-chain <chain>` | Full validation: source distribution, pricing coverage, amount_usd sanity, EOA coverage, legacy comparison. |

**Caveat — Stage 8 DONE-check is coarse.** The orchestrator's Stage 8 condition only verifies `enabled_facts` is non-empty, not whether `'traces'` specifically is present. For these 11 chains — which already have `events`/`blocks`/`transactions` enabled from original onboarding — the orchestrator will mark Stage 8 as DONE and attempt to skip it. Work around by invoking `/configure-chain-for-combined-evm <chain> traces` directly, or by passing `--from 8` to force re-entry at that stage.

### Chain 12 (tron — `tx_value` fallback)

```bash
/onboard-nextgen-chain tron --from "native transfers"
```

Jumps directly to Stage 18, skipping all traces steps. Stage 18's preflight sees `'traces'` is not in tron's `enabled_facts` and routes to the `tx_value` branch. Stages 19–20 proceed normally.

---

## Validation criteria by bucket

Parity checks compare `amount_raw` only — `amount_native` differences are expected due to decimal-source divergence (nextgen uses CoinGecko, legacy uses Flipside).

| Bucket | Legacy model | Pass criteria |
|---|---|---|
| **B1** (full P2P parity) | `fact_<chain>_p2p_native_transfers` | (1) daily `amount_raw` volume diff ≤ ±10% on last 30 days; (2) `native_transfer_source` distribution: `trace` dominant, `gas_fee` non-zero, `tx_value` = 0; (3) `from_eoa_pct` ≥ 90%; (4) `CORE.METRICS.EVM_P2P_TRANSFER_METRICS` returns non-zero rows for chain |
| **B2** (volume/count) | `fact_<chain>_native_token_transfers` | (1) daily transfer count within ±20% of legacy on last 30 days; (2) top-100 sender addresses overlap ≥ 70% with legacy; (3) `trace` + `gas_fee` sources populated |
| **B3** (tron, `tx_value` only) | `fact_tron_p2p_native_transfers` | (1) daily count within ±30% (source divergence expected — legacy uses Flipside traces, nextgen uses tx.value); (2) explicit note in validation report explaining source difference; (3) `tx_value` + `gas_fee` sources populated, no `trace` |
| **B4** (sei, non-standard) | `fact_sei_evm_native_transfers` | same as B2 |

Any check failure → open an issue tied to the rollout tracking issue, do NOT proceed to the next chain until resolved.

---

## Pre-rollout prep (one-time, before step 1)

- [ ] Update stale memory: `project_native_transfers_pr_3769.md` — mark the two bugs (amount_usd inflation, 2× overcount) as fixed on main (PRs #3769, #3886). Remove the "Do NOT merge" warning.
- [ ] Commit this rollout plan to a new branch + PR.
- [ ] Size Phase 9 (traces materialize) warehouses per chain using `/size-chain-warehouses`. Working sizing assumption: hyperevm/sei/sonic on LARGE; plasma/avalanche/celo/kaia on XL; arbitrum/optimism on 2XL; polygon/base on 3XL.
- [ ] Confirm full-refresh strategy for `fact_evm_native_transfers`. The existing `CORE.EVM.NATIVE_TRANSFERS` has a stale 2026-01-27 snapshot. First chain run (hyperevm) will append, not refresh. Decide whether a one-time `allow_full_refresh_evm_native_transfers: true` run is warranted before step 1 to clear the stale snapshot, or if incremental append is acceptable.
- [ ] File rollout tracking issue (see "Tracking" below).

---

## Risks & mitigations

| Risk | Mitigation |
|---|---|
| `fact_evm_traces` cold-start run for base (19 TB) times out or exceeds warehouse budget | Size at 3XL; schedule off-hours; split by date range if needed via scoped `fully_backfill_chains` runs |
| A chain's Bronze trace data has provider-specific schema quirks (per-chain Gold view compiles but unified UNION ALL fails) | Stage 10 row-count validation catches this; fail fast, fix the per-chain Gold view before proceeding |
| Legacy parity fails for a B1 chain (e.g., arbitrum, volume diff >10%) | Pause rollout; investigate source differences (legacy provider vs nextgen Bronze); file issue; either adjust threshold with documented justification or fix upstream |
| Snowflake auth expires during a long traces build | Per `nextgen_dbt/CLAUDE.md` — re-authenticate before long runs; failed runs are safe to retry (no partial writes) |
| `fully_backfill_chains` pattern lands duplicates for a chain that was previously touched | Pre-run `SELECT COUNT(*) FROM CORE.EVM.NATIVE_TRANSFERS WHERE chain = '<chain>'` — if non-zero, decide full-refresh vs delete-chain-then-backfill |
| Base + polygon storage costs noticed by finance before rollout completes | Surface storage forecast early via the tracking issue; get explicit sign-off on the 52 TB spend before step 10 (polygon) |

---

## Tracking

GitHub tracking issue (to be filed): **"Roll out native transfers + traces to 12 chains"**

The tracking issue contains a 12-item checklist (one per chain, in rollout order). Each item is marked complete when Stage 20 validation passes and the enablement report is committed to `nextgen_dbt/documentation/migration_validation_reports/`.
