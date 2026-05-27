# Sunset Decisions Log — `_artemis` + `_p2p` Retirement

**Scope:** chronological ratifications from the 2026-05-17 → 2026-05-18 session that locked the `_raw` + `_scrubbed` flavor design and the retirement of `_artemis` + `_p2p` from QH/production consumption.

**Maintenance:** append-only. The canonical comprehensive log is now at [`flavors/decisions_log.md`](flavors/decisions_log.md). This file retained as a historical sunset-specific log.

---

## 2026-05-17 — USDe/USDT empirical deep-dive

### Initial dispatch
Deep-dive on USDe + USDT ETH transfer-volume divergence flagged in 5/17 snap. Trigger for the entire flavor design re-think.

Empirical findings (USDe ETH 2026-05-16):
- legacy `fact_ethereum_stablecoin_metrics_all`: 409,803,950
- parity cube `parity_agg_daily_token_transfer_metrics`: 409,605,435
- legacy `fact_ethereum_stablecoin_metrics_artemis`: 294,510,385
- legacy `fact_ethereum_stablecoin_metrics_p2p`: 16,609,245
- production cube `agg_daily_token_transfer_metrics`: 578,948,233

---

## 2026-05-18 — flavor design ratification

### Deprecate `_p2p` + `_artemis` intent

Establishes the sunset intent. Specific flavor names ratified in later messages.

### Initial design ask
Three asks: (1) where does legacy `_all` flow / is it vestigial; (2) clarify diff naming; (3) end-state recommendation.

*Outcome:* (1) Legacy `_all` NOT vestigial — consumed via `stablecoin_metrics_automatic_labels` macro → 26 production `ez_*` models. (2) parity vs legacy is `parity_all` vs `legacy_all` (NOT `_artemis`) — confirmed empirically.

### Pushback on parity-flavor finding
Empirical verification: parity cube IS legacy `_all` recreation. USDe ETH 5/16: legacy `_all` $409.8M ≈ parity $409.6M (~0.05%); legacy `_artemis` $294.5M (-28% smaller). Hypothesis refuted.

### Ratify: ONLY build `all` flavor in nextgen
Nextgen ONLY builds `all` flavor via conditionals. Two `_all`-shaped cubes today (production raw + parity legacy-recreation).

### Architectural ask: single cube with paired columns
Option A (single wide cube with paired CASE-WHEN columns) RECOMMENDED. ~50-60% storage reduction; atomic refresh; lower switching cost. Chris ratified.

### RATIFY: `_scrubbed` semantics
*Authoritative definition:* `_scrubbed` = legacy `_all` arm filter recreation — NULL/zero + self-transfer + intra-CEX tx-level same-app exclusion + COALESCE-to-1. Nothing from `_artemis` (no Ethena c2c removal). Nothing from `_p2p` (no transfer-type subset).

### Docs request
Ship ratified docs at `flavors/`; then en-masse drift review of existing `metrics/` docs.

*Outcome:* PR #4733 ships 5 docs in `flavors/`. PR #4735 ships drift-fix (this PR family).

### Empirical inventory ask
Two grep asks. Outcome: (1) NO separate materialized cubes for `_p2p`/`_artemis` in nextgen. (2) YES for `_p2p` in QH (2 views + 1 migration-validation view). NO for `_artemis` direct.

### Option B drift-fix ratify
Ratified comprehensive drift fix — 2 STALE + 9 ratify-link banners. Outcome: PR #4735.

### INDEX.md addition
Nav-pointer `INDEX.md` at metrics/ top level for Engineering team. Shipped in PR #4735.

### Decision log + initial eoa assessment ask
Initial eoa verdict (KEEP all 6) had wrong reasoning — superseded by ratify + PR #4736.

### Drop `p2p_supply_*` from supply cubes
Chris ratified dropping `p2p_supply_*` + `p2p_holder_count` columns from supply cubes. These were `_p2p` arm mirrors, inconsistent with the `_p2p` retirement. PR #4736 implements.

### Sharper `is_wallet` trace
Empirical re-trace via `classify_labeled_transfer_type` macro (`nextgen_dbt/macros/evm/classify_labeled_transfer_type.sql:54-87`). `is_wallet` emits 8 of 14 `labeled_transfer_type` values: `p2p`, `cex_deposit`, `cex_withdrawal`, `cex_internal`, `defi_deposit`, `defi_withdrawal`, `wallet_to_contract`, `contract_to_wallet`. `_scrubbed` does NOT require `is_wallet` (legacy `_all` arm filter set uses `from != to`, sub-category IDs, amount checks). Both the prior wallet-trace verdicts superseded by PR #4736's canonical [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) §"eoa_addresses assessment" (PARTIAL DROP: 2 supply joins DROP, 4 labeled-view joins KEEP).

### Deeper utilization audit
Deeper audit of the 8 wallet-dependent labels + 3 sunset options. Recommend Option C: keep labels emitting (preserve taxonomy) but drop metric-tier consumers. See [`wallet_label_utilization_audit.md`](wallet_label_utilization_audit.md).

### Durable-source-of-truth docs principle
Docs in dbt repo MUST self-contain decisions. NO links to transient planning docs. Re-explain inline or migrate content into the repo.

### Option C ratified on wallet label sunset
KEEP all 8 wallet-dependent labels EMITTING upstream. DROP metric-tier consumers (vw_comparison_*_p2p, vw_evm_p2p_transfer_metrics, p2p/artemis catalog entries). `eoa_addresses` join: stays in 4 labeled views (per PR #4736).

### Final pass at PR #4733 as canonical reference
Update the 5 flavor docs as canonical comprehensive reference. Strip external planning-doc refs per durable-source-of-truth. Cite PRs inline. Outcome: PR #4733 ships canonical comprehensive `flavors/` docs.

### Clarification: `_artemis` is a SEPARATE pipeline arm
`_artemis` IS a separate pipeline arm (not just filter label). Source: `macros/stablecoins/stablecoin_metrics_artemis.sql` with MEV exclusion + intra-CEX same-app + rank-1 collapse. Legacy `_all` arm is thin (just amount > 0 + COALESCE-to-1). Outcome: `pipeline_arms.md` shipped as canonical 3-arm reference.

### Expand metric + pipeline definitions
Build out per-metric + per-pipeline definitions across all of `documentation/metrics/` for BOTH legacy + nextgen. Outcome: definitions/* updates + legacy_methodology/overview.md expansion + pipeline_arms.md shipped via this PR + PR #4733 ratify.

---

## Post-#5066 / #5051 metrics-refactor cleanup — superseded reference docs removed

Five "superseded reference" pages for the `_p2p` and `_artemis` flavor sunsets removed across two cleanup sweeps tied to the metrics naming + Phase-3 entity-family work. Topic and rationale below; this entry is the durable archaeology pointer.

### Files removed

`gaps/` (removed during the post-#5066 docs sweep — see PR #5104):
- `gaps/chain_grain_p2p_artemis_rollups.md`
- `gaps/nextgen_p2p_cube.md`
- `gaps/nextgen_artemis_cube.md`

`definitions/` (removed during this cleanup sweep):
- `definitions/transfer_volume_p2p.md`
- `definitions/transfer_volume_artemis.md`

### Topic sunset

- The `_p2p` pipeline arm — sunset entirely in nextgen consumption. Legacy `fact_<chain>_stablecoin_metrics_p2p` tables remain on disk for historical reference; no nextgen mirror planned. `vw_evm_p2p_transfer_metrics` already removed.
- The `_artemis` pipeline arm — sunset entirely in nextgen consumption. `_artemis`-distinguishing methodology (MEV exclusion + intra-CEX/MM same-app exclusion + rank-1 transfer collapse) NOT inherited into `_scrubbed`.

### Why

- Ratified via Erlich synthesis C1.1: the `_raw` + `_scrubbed` flavor pair on the wide-cube design supersedes both legacy arms for production / QH consumption.
- The non-additivity reasoning the `chain_grain_p2p_artemis_rollups.md` page preserved (COUNT(DISTINCT) doesn't compose under SUM at chain grain) is captured durably in [`nextgen_architecture/supply_methodology_audit.md`](nextgen_architecture/supply_methodology_audit.md) and inline in the chain-grain cubes themselves.

### Archaeology

- Pre-deletion content recoverable via `git log --diff-filter=D -- <path>` against the file paths above.
- The chronological sunset rationale is preserved in the 2026-05-17 / 2026-05-18 entries above in this log + [`flavors/decisions_log.md`](flavors/decisions_log.md).
- The metric-name strings `stablecoin_transfer_volume_p2p` and `stablecoin_transfer_volume_artemis` remain active as keys in `contracts/metrics_parity_index.yml` + `contracts/validation_thresholds.yml` for legacy comparison — the metric identifiers persist even though the per-metric definition docs are gone.

---

## Decision summary table

| Decision | Ratified by | Status |
|---|---|---|
| Deprecate `_p2p` + `_artemis` from QH/production | Chris | RATIFIED |
| Parity cube replicates legacy `_all` (not `_artemis`) | Empirical (Joanna) | VERIFIED |
| Nextgen only builds `all` flavor via conditionals | Chris | RATIFIED |
| Single-cube architecture with paired `_observed` + `_filtered` columns | Chris | RATIFIED |
| `_scrubbed` semantic = legacy `_all` arm filter recreation (exact) | Chris | RATIFIED |
| Ship fresh ratified docs at `flavors/` | Chris | DONE (PR #4733) |
| Empirical inventory of `_p2p`/`_artemis` consumption | Joanna | DONE (PR #4735) |
| Option B drift fix (2 stale + 9 banners) | Chris | DONE (PR #4735) |
| Add `INDEX.md` nav-pointer | Chris | DONE (PR #4735) |
| Compile structured decision log | Chris | DONE (this file + canonical at `flavors/decisions_log.md`) |
| Drop `p2p_supply_*` from supply cubes | Chris | DONE (PR #4736) |
| `_scrubbed` does NOT require `is_wallet` (initial reasoning wrong; corrected by PR #4736) | Joanna empirical | SUPERSEDED → PR #4736 |
| Option C ratified for wallet label sunset (keep emitting, drop metric-tier consumers) | Chris | RATIFIED |
| Durable-source-of-truth docs principle | Chris | RATIFIED |
| Canonical comprehensive reference at PR #4733 | Chris | DONE (PR #4733) |
| `_artemis` IS separate pipeline arm; `_scrubbed` mirrors `_all` only | Chris | DOCUMENTED ([`pipeline_arms.md`](pipeline_arms.md)) |
| Expand metric + pipeline definitions across all docs | Chris | DONE (this PR + PR #4733) |
| Remove 5 superseded `_p2p` / `_artemis` reference pages (3 `gaps/` + 2 `definitions/`) | Chris (ratify tg 6369) | DONE (PRs #5104 + this PR) |

## Open items still pending Chris ratify

1. `_scrubbed` USD treatment when pricing missing — defaulting to RETAIN per ratified design (legacy COALESCE-to-1)
2. ~~Intra-CEX filter scope alignment — Peter audit pre-cutover (parity cube vs `legacy_all_filter.sql` macro)~~ RESOLVED by parity cube retirement — `_scrubbed` consumes `legacy_all_filter()` directly; self-transfer / intra-CEX semantics lifted to the upstream labeled-view `is_*_circulating` flags (Phase 3 Option B).
3. ~~`status_lg_parity` rename timing in QH — atomic vs alias approach~~ SHIPPED via PR #4827 (`status_lg_parity` → `status_lg_scrubbed`) and PR #4830 (full-word `vs` pattern → `status_legacy_vs_scrubbed`, `status_legacy_vs_raw`, `status_scrubbed_vs_raw`).
4. Should the 8 wallet-dependent labels be sunset as a group? (Per Option C: NO for now; revisit if wallet tagging rebuilt)
5. Wallet-tagging rebuild trigger criterion

## Cross-references

- [`pipeline_arms.md`](pipeline_arms.md) — canonical 3-arm framework
- [`flavors/README.md`](flavors/README.md) — ratified flavor design
- [`flavors/decisions_log.md`](flavors/decisions_log.md) — canonical comprehensive decisions log (supersedes this sunset-specific log)
- [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) — `_p2p`/`_artemis` consumption inventory
- [`wallet_label_utilization_audit.md`](wallet_label_utilization_audit.md) — Option C ratify audit
- [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) §"eoa_addresses assessment" — canonical EOA-join verdict (PR #4736)
- [`INDEX.md`](INDEX.md) — engineering nav-pointer
- `is_wallet` macro source: `nextgen_dbt/macros/evm/classify_labeled_transfer_type.sql:54-87`
