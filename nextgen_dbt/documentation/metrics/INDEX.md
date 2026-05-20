# Metrics Documentation — Index

**Audience:** Engineering team rescoping the QH UI, new analysts, anyone navigating this directory.
**Last updated:** 2026-05-18

---

## START HERE

| If you want... | Read this first |
|---|---|
| **Which tables QH actually reads** (per-file input inventory) | [`quality_hub_input_inventory.md`](quality_hub_input_inventory.md) |
| **Interactive lineage diagram** of EVM metrics + QH | [`data_flow/evm_metrics_data_flow.html`](data_flow/evm_metrics_data_flow.html) (open in browser) — JSON at [`data_flow/evm_metrics_data_flow.json`](data_flow/evm_metrics_data_flow.json) |
| **Pipeline-arm framework** (legacy 3 arms + nextgen 2 flavors mapping) | [`pipeline_arms.md`](pipeline_arms.md) |
| **Current ratified flavor design** (`_raw` + `_scrubbed`, retire `_artemis`/`_p2p`) | [`flavors/README.md`](flavors/README.md) |
| The exact filter set for `_scrubbed` | [`flavors/scrubbed.md`](flavors/scrubbed.md) |
| What changes for the QH UI / migration | [`flavors/migration_from_legacy.md`](flavors/migration_from_legacy.md) |
| Decision history with Chris tg msg IDs | [`flavors/decisions_log.md`](flavors/decisions_log.md) (canonical) or [`sunset_decisions_log.md`](sunset_decisions_log.md) (historical) |
| Empirical inventory of `_p2p`/`_artemis` consumption in code | [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) |
| `eoa_addresses` join verdict (PR #4736) | [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) §"eoa_addresses assessment" |
| 8 wallet-dependent `labeled_transfer_type` audit | [`wallet_label_utilization_audit.md`](wallet_label_utilization_audit.md) |

## Current flavor design (one-line summary)

Nextgen ships **two flavors** per metric: **`_raw`** (truly raw, no filters) and **`_scrubbed`** (legacy `_all` arm mirror: NULL/zero + COALESCE-to-1 minimum scope). Legacy `_artemis` and `_p2p` arms are **retired from QH/production consumption** — legacy facts retained on disk for historical reference only. See [`flavors/`](flavors/) for the canonical specification + [`pipeline_arms.md`](pipeline_arms.md) for the arm-by-arm filter inventory.

## Implementation status on `main`

This directory documents the **ratified route forward**, not a claim that every cleanup step has already landed on `main`. Transitional objects may still exist while the rollout is in progress: parity cubes, `status_lg_parity`, `_p2p` comparison views, `_p2p` / `_artemis` metric catalog rows, and p2p supply columns. Treat those as migration scaffolding unless a current doc in `flavors/` says otherwise.

The unambiguous destination is:

1. `_raw` and `_scrubbed` are the supported nextgen flavors.
2. `_scrubbed` mirrors legacy `_all`; it does **not** inherit `_p2p` or `_artemis` methodology.
3. `_p2p` and `_artemis` remain documented as legacy arms, but they sunset from QH / production metric consumption.
4. Any future `_p2p` or `_artemis` rebuild requires a new ratify pass; the superseded gap pages are historical reference, not active plans.

## Pipeline arm summary

Legacy stablecoin metrics ship in **3 SEPARATE pipeline arms** per chain (not just filter labels on a shared pipeline):
- **`_all` arm** — `stablecoin_metrics_all.sql`; thin (amount > 0 + COALESCE-to-1). Nextgen equivalent: `_scrubbed`.
- **`_p2p` arm** — `stablecoin_metrics_p2p.sql`; transfer-type subset. SUNSET ENTIRELY in nextgen.
- **`_artemis` arm** — `stablecoin_metrics_artemis.sql`; MEV exclusion + intra-CEX same-app + rank-1 collapse. SUNSET ENTIRELY in nextgen; methodology NOT inherited into `_scrubbed`.

Full arm-by-arm filter inventory + per-metric mapping table at [`pipeline_arms.md`](pipeline_arms.md).

## Doc hierarchy

| Path | Scope | When to read |
|---|---|---|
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
| `nextgen_architecture/` | Nextgen `gold_protocol_contracts` schema + Bolton Option X | 9th — implementation context |
| `cross_chain_anchor/` | Joanna's empirical drift findings (USDe, USDT, crvUSD) | 10th — empirical anchor |
| `dim_tables_by_chain/` | Per-chain dim refs (17 chains) | 11th — operational ref |
| `implementation_path/` | Parity-audit backwards-compat plan (Phase 2 sequencing) | 12th — historical implementation context |
| `gaps/` | Active gaps plus superseded `_p2p` / `_artemis` gap investigations retained for history | 13th — punch list / historical context |
| `synthesis/` | Cross-lens synthesis + open questions (Phase 2 audit) | 14th — historical synthesis |
| `rollout_playbook.md` | Per-chain parity-rollout playbook (Phase 2) | reference |
| `decisions_log.md` | Append-only ratified-decisions log (broader scope, parity-audit framing) | reference |
| `sunset_decisions_log.md` | Sunset-specific chronological log | reference |

**Note:** much of this directory documents the **legacy→parity audit** (Phase 2). The ratified production-flavor design (Phase 3) lives in `flavors/`. The two are complementary — `flavors/_scrubbed` is the operational replacement of the parity layer that the rest of this directory audits.

## Relevant PRs

- **#4724** — D1 dispatch (ETH parity rollout)
- **#4727** — Bootstrap (legacy dim → nextgen seed migration)
- **#4731** — `trace-contract-pair-upstream` methodology skill
- **#4733** — `flavors/` ratified design docs
- **#4734** — A1 spine bug fix: `ROW_NUMBER` partition by chain; supply rows expand 34x post-merge
- **#4735** — drift-fix: banners + INDEX + inventory + sunset_decisions_log + `pipeline_arms.md` + wallet_label_utilization_audit
- **#4736** — EOA partial drop: supply cubes drop join (p2p_supply_* were `_p2p` mirrors); labeled views keep + `legacy_consumption_inventory.md` §"eoa_addresses assessment"
- **#4737** — closed (no surviving artifact)

## Engineering team handoff brief

1. **Start with [`pipeline_arms.md`](pipeline_arms.md)** for the framework (3 legacy arms + 2 nextgen flavors).
2. **Read [`flavors/README.md`](flavors/README.md)** for the ratified nextgen design.
3. **Read [`flavors/scrubbed.md`](flavors/scrubbed.md)** for the exact filter set `_scrubbed` should apply (= legacy `_all` arm mirror).
4. **Read [`flavors/migration_from_legacy.md`](flavors/migration_from_legacy.md)** for the sequencing of changes.
5. **Read [`flavors/decisions_log.md`](flavors/decisions_log.md)** for the rationale + tg msg IDs.
6. **Read [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md)** for empirical inventory + unwind effort.
7. **For QH UI scope:** see semantic recommendations in [`flavors/migration_from_legacy.md`](flavors/migration_from_legacy.md) for cross-fleet asks to Erlich's frontend team.
