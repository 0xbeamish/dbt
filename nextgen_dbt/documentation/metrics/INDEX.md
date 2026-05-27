# Metrics Documentation — Index

**Audience:** Engineering team rescoping the QH UI, new analysts, anyone navigating this directory.
**Last updated:** 2026-05-26 (post Quality Hub target-state planning)

---

## START HERE

| If you want... | Read this first |
|---|---|
| **Quality Hub target-state refactor plan** (wide metrics cubes, long QH canonical observations, wide serving views, semantic config, stablecoin adapter sibling track) | [`planning/2026-05-26-quality-hub-metrics-cubes-target-state-refactor.md`](planning/2026-05-26-quality-hub-metrics-cubes-target-state-refactor.md) |
| **Per-cube reference** (alias / FQN / grain / measures / consumers, all 14 daily cubes + dormant rollups) | [`metrics_tables_overview.md`](metrics_tables_overview.md) |
| **Cube naming + grain conventions** (normative spec: pattern, dim-slot, grain-slot canonical order, asset_class verdict, `_observed`/`_filtered` transfer flavor discipline) | [`decisions/metrics_naming_and_grain_conventions.md`](decisions/metrics_naming_and_grain_conventions.md) |
| **Which tables QH actually reads** (per-file input inventory) | [`quality_hub_input_inventory.md`](quality_hub_input_inventory.md) |
| **Interactive lineage diagram** of EVM metrics + QH | [`data_flow/evm_metrics_data_flow.html`](data_flow/evm_metrics_data_flow.html) (open in browser) — JSON at [`data_flow/evm_metrics_data_flow.json`](data_flow/evm_metrics_data_flow.json) |
| **Pipeline-arm framework** (legacy 3 arms + nextgen 2 flavors mapping) | [`pipeline_arms.md`](pipeline_arms.md) |
| **Current ratified flavor design** (`_observed` + `_filtered`, retire `_artemis`/`_p2p`) | [`flavors/README.md`](flavors/README.md) |
| The exact filter set for `_filtered` | [`flavors/filtered.md`](flavors/filtered.md) |
| What changes for the QH UI / migration | [`flavors/migration_from_legacy.md`](flavors/migration_from_legacy.md) |
| Decision history with Chris tg msg IDs | [`flavors/decisions_log.md`](flavors/decisions_log.md) (canonical) or [`sunset_decisions_log.md`](sunset_decisions_log.md) (historical) |
| Empirical inventory of `_p2p`/`_artemis` consumption in code | [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) |
| `eoa_addresses` join verdict (PR #4736) | [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) §"eoa_addresses assessment" |
| 8 wallet-dependent `labeled_transfer_type` audit | [`wallet_label_utilization_audit.md`](wallet_label_utilization_audit.md) |
| **Layer-by-layer audit of supply calculation** (silent failure modes, dim-staleness, NULL-cascade paths through L0→L10) | [`nextgen_architecture/supply_methodology_audit.md`](nextgen_architecture/supply_methodology_audit.md) |
| **Quality Hub data structure — current durable architecture reference plus 2026-05-26 target-state note** (current two-asset SSOT design; target plan moves canonical storage to long observations with wide serving views) | [`nextgen_architecture/quality_hub_data_structure.md`](nextgen_architecture/quality_hub_data_structure.md) |
| **SSOT cross-source delta audit** (post-rematerialization findings — quantifies FAIL clusters, separates real divergence from threshold-band artifacts from methodology gaps; queries + framing reusable as a template for any future post-re-mat investigation) | [`quality_audits/ssot_cross_source_delta_audit.md`](quality_audits/ssot_cross_source_delta_audit.md) |
| **How legacy prices stablecoins** (CG-first waterfall + per-CG-id allowlist + `else 1` proxy; non-USD-peg + RWA coverage gap analysis) | [`legacy_methodology/pricing_waterfall.md`](legacy_methodology/pricing_waterfall.md) |
| **`amount_raw` NULL extraction contract — architecture** (why upstream emits NULL by design, why downstream consumers MUST filter, why COALESCE-to-0 violates the contract, legacy vs nextgen layer placement, rule for new code) | [`nextgen_architecture/extraction_null_contract.md`](nextgen_architecture/extraction_null_contract.md) |
| **`amount_raw` NULL extraction contract — incident postmortem** (2026-05-24 `build_ab_cte_filter` precedence bug that neutered the consumer-side filter; fix + signature pattern + sibling-VM scope) | [`legacy_methodology/extraction_null_contract.md`](legacy_methodology/extraction_null_contract.md) |

## Current flavor design (one-line summary)

Nextgen transfer cubes ship **two flavors** per comparable transfer metric: **`_observed`** (truly raw, no filters) and **`_filtered`** (legacy `_all` arm mirror: NULL/zero + COALESCE-to-1 minimum scope). Supply/holder cubes use the component vocabulary (`total_*`, `bridged_*`, `treasury_*`, `premint_*`, `peg_stability_*`, `wrap_mint_*`) with circulating derived downstream. Legacy `_artemis` and `_p2p` arms are **retired from QH/production consumption** — legacy facts retained on disk for historical reference only. See [`flavors/`](flavors/) for the canonical transfer specification + [`pipeline_arms.md`](pipeline_arms.md) for the arm-by-arm filter inventory.

## Implementation status on `main`

The ratified design has substantially landed. Key state as of 2026-05-26:

**LANDED:**
- Wide-cube refactor: production transfer cubes emit paired `_observed` + `_filtered` columns for comparable transfer measures.
- Supply/holder cubes emit total + named component columns; comparison views derive circulating as `total - components`.
- Chainless transfer rollups derive from chain-bearing tiers where possible and carry `contributing_chains`, `contributing_chain_count`, `chain_scope_label`, and `chain_scope_hash`.
- Parity cube source files retired.
- EOA-join cleanup from supply cubes (PR #4736).
- Phase 4 protocol_contracts unified design (`peg_stability_mechanism` umbrella, junction crosswalk dim, two-filter anti-join via `scrubbed_exclusion_*()` macros, QH `vs` vocabulary) — see `decisions/2026-05-19-*.md`.
- QH comparison axes: `status_legacy_vs_scrubbed`, `status_legacy_vs_raw`, `status_scrubbed_vs_raw` (PR #4830).

**STILL TRANSITIONAL ON `main`:**
- `vw_evm_p2p_transfer_metrics.sql` + `macros/comparison/legacy_p2p_filter.sql` still exist (cleanup pending).
- `p2p`/`artemis` branches in `macros/comparison/compare_stablecoin_volume_for_branch.sql` still present.
- 6 `p2p_stablecoin_*` + 4 `artemis_stablecoin_*` rows in `metric_catalog_seed.csv` still present.
- SVM metrics cube (`agg_daily_svm_token_transfer_metrics`) exists but lacks QH wiring + bridge crosswalk entries.
- MoveVM/SVM enriched views still use inline `('treasury', 'bridge')` literals (have not converged to the `scrubbed_exclusion_contract_types()` macro path).

The unambiguous destination is:

1. `_observed` and `_filtered` are the supported nextgen transfer flavors.
2. `_filtered` mirrors legacy `_all`; it does **not** inherit `_p2p` or `_artemis` methodology.
3. `_p2p` and `_artemis` remain documented as legacy arms, but they sunset from QH / production metric consumption.
4. Any future `_p2p` or `_artemis` rebuild requires a new ratify pass; the superseded gap pages are historical reference, not active plans.

## Pipeline arm summary

Legacy stablecoin metrics ship in **3 SEPARATE pipeline arms** per chain (not just filter labels on a shared pipeline):
- **`_all` arm** — `stablecoin_metrics_all.sql`; thin (amount > 0 + COALESCE-to-1). Nextgen equivalent: `_filtered`.
- **`_p2p` arm** — `stablecoin_metrics_p2p.sql`; transfer-type subset. SUNSET ENTIRELY in nextgen.
- **`_artemis` arm** — `stablecoin_metrics_artemis.sql`; MEV exclusion + intra-CEX same-app + rank-1 collapse. SUNSET ENTIRELY in nextgen; methodology NOT inherited into `_filtered`.

Full arm-by-arm filter inventory + per-metric mapping table at [`pipeline_arms.md`](pipeline_arms.md).

## Doc hierarchy

| Path | Scope | When to read |
|---|---|---|
| `metrics_tables_overview.md` | **Per-cube reference** — alias / FQN / grain / measures / consumers for all 14 daily cubes + dormant rollups. Companion to `decisions/metrics_naming_and_grain_conventions.md`. | reference — start here for "what cubes exist" |
| `planning/2026-05-26-quality-hub-metrics-cubes-target-state-refactor.md` | **QH target-state implementation plan** — ratifies wide metrics cubes, long QH observations, semantic config, pairwise diffs, grid serving views, and stablecoin adapter sibling track. | implementation planning — start here for the refactor |
| `decisions/metrics_naming_and_grain_conventions.md` | **Normative naming + grain spec** — naming pattern, dim-slot + grain-slot vocabulary with canonical order, asset_class selective-keep verdict, `_observed`/`_filtered` transfer flavor discipline, migration discipline, SSOT integration. | reference — read before authoring any new cube |
| `quality_hub_input_inventory.md` | **Per-file inventory of QH model inputs** (which nextgen cubes + legacy tables each `models/quality_hub/` SQL reads) | reference — companion to `quality_hub_failure_stack_flavors.md` |
| `data_flow/` | **EVM metrics + QH data-flow artifacts** — `evm_metrics_data_flow.json` (machine-readable), `evm_metrics_data_flow.html` (interactive viewer), `generate.py` (regenerator). 78 nodes / 138 edges. | reference — open the HTML in a browser to navigate the graph; consume JSON from tooling |
| `pipeline_arms.md` | **Legacy arms + nextgen flavors canonical mapping** | 1st — framework |
| `flavors/` | **Current ratified nextgen design** | 2nd — nextgen detail |
| `flavors/decisions_log.md` | Canonical chronological ratifications | 3rd — decision context |
| `legacy_consumption_inventory.md` | Empirical `_p2p`/`_artemis` consumption + unwind effort | 4th — implementation prep |
| `wallet_label_utilization_audit.md` | 8 wallet-dependent label audit + Option C ratify | 5th — wallet tagging context |
| `legacy_consumption_inventory.md` §"eoa_addresses assessment" | EOA-join verdict (PR #4736) | 6th — EOA context |
| `definitions/` | Per-metric specifications (arm-aware per `pipeline_arms.md` table) | 7th — metric specs |
| `legacy_methodology/` | Historical SQL archaeology for legacy arm filter sets | 8th — per-arm deep dive |
| `nextgen_architecture/` | Nextgen `gold_protocol_contracts` schema + Bolton Option X + **`supply_methodology_audit.md`** — layer-by-layer audit of the EVM supply pipeline (L0→L10) cataloguing silent failure modes (NULL-cascade, dim-staleness, comparison-surface) and open methodology gaps | 9th — implementation context |
| `cross_chain_anchor/` | Joanna's empirical drift findings (USDe, USDT, crvUSD) | 10th — empirical anchor |
| `dim_tables_by_chain/` | Per-chain legacy dim refs (15 chains with premint/bridge dims + provenance schema-prospective) | 11th — operational ref |
| `decisions/` | Per-decision dated docs (2026-05-19 protocol_contracts unified-design ratifications, PRs #4796/#4797/#4801/#4804/#4813/#4814/#4827/#4830) | 12th — Phase 4 chronology |
| `gaps/` | Active gaps plus superseded `_p2p` / `_artemis` gap investigations retained for history | 13th — punch list / historical context |
| `archive/` | Fully-superseded docs (Phase 2 `implementation_path/`, `synthesis/`, `rename_history_audit_pending.md`) | 14th — historical reference only |
| `rollout_playbook.md` | Per-chain parity-rollout playbook (Phase 2 sections marked historical) | reference |
| `decisions_log.md` | Append-only ratified-decisions log (broader scope, parity-audit framing) | reference |
| `sunset_decisions_log.md` | Sunset-specific chronological log | reference |

**Note:** much of this directory documents the **legacy→parity audit** (Phase 2). The ratified production-flavor design (Phase 3) lives in `flavors/`. The two are complementary — `_filtered` is the operational replacement of the parity layer that the rest of this directory audits.

## Relevant PRs

- **#4724** — D1 dispatch (ETH parity rollout)
- **#4727** — Bootstrap (legacy dim → nextgen seed migration)
- **#4731** — `trace-contract-pair-upstream` methodology skill
- **#4733** — `flavors/` ratified design docs
- **#4734** — A1 spine bug fix: `ROW_NUMBER` partition by chain; supply rows expand 34x post-merge
- **#4735** — drift-fix: banners + INDEX + inventory + sunset_decisions_log + `pipeline_arms.md` + wallet_label_utilization_audit
- **#4736** — EOA partial drop: supply cubes drop join (p2p_supply_* were `_p2p` mirrors); labeled views keep + `legacy_consumption_inventory.md` §"eoa_addresses assessment"
- **#4737** — closed (no surviving artifact)
- **#4796** — Phase 1: junction crosswalk dim schema + `peg_stability_mechanism` umbrella rename
- **#4797** — Phase 2: crosswalk export script + initial 61+6 seed rows
- **#4801** — Phase 2 followup: MakerDAO USDC PSM re-added with NULL parent + `token_collateral_circulating` crosswalk row
- **#4804** — Phase 3: Option B two-filter anti-join via `scrubbed_exclusion_*()` macros
- **#4813** — Phase 4 NEARVM extension (Rainbow + Omni Bridge wrap-mint)
- **#4814** — Phase 4 composite `(chain, contract_address)` FK on crosswalk, warn-severity at landing
- **#4827** — `status_lg_parity` → `status_legacy_vs_scrubbed` rename
- **#4830** — QH vocabulary full-word `vs` pattern (5 identifier renames)

## Engineering team handoff brief

1. **Start with [`pipeline_arms.md`](pipeline_arms.md)** for the framework (3 legacy arms + 2 nextgen flavors).
2. **Read [`flavors/README.md`](flavors/README.md)** for the ratified nextgen design.
3. **Read [`flavors/filtered.md`](flavors/filtered.md)** for the exact filter set `_filtered` should apply (= legacy `_all` arm mirror).
4. **Read [`flavors/migration_from_legacy.md`](flavors/migration_from_legacy.md)** for the sequencing of changes.
5. **Read [`flavors/decisions_log.md`](flavors/decisions_log.md)** for the rationale + tg msg IDs.
6. **Read [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md)** for empirical inventory + unwind effort.
7. **For QH UI scope:** see semantic recommendations in [`flavors/migration_from_legacy.md`](flavors/migration_from_legacy.md) for cross-fleet asks to Erlich's frontend team.
