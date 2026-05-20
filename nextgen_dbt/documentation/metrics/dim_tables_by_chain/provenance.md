# Dim tables — provenance

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for provenance.

**Status:** Lens 3 (Joanna) per-contract breakdown (0 rows) AND Lens 1 (Peter) macro coverage — both filled.

---

## Tables

**No legacy premint/bridge dim SQL files exist for provenance** in `models/staging/provenance/`. Provenance is included in the legacy chain set (`agg_daily_stablecoin_breakdown_with_labels_silver.sql:35` chain_list) but has no per-chain dim infrastructure committed.

| Table | Status |
|---|---|
| `fact_provenance_stablecoin_premint_addresses` | NOT COMMITTED — no SQL file in `models/staging/provenance/` |
| `fact_provenance_stablecoin_bridge_addresses` | NOT COMMITTED — no SQL file in `models/staging/provenance/` |

## Per-contract breakdown

_No contracts registered._

## Notes

Provenance is in scope for the legacy chain list but has no legacy stablecoin dim SQL files. The chain falls into the default no-dim branches in both `stablecoin_metrics_automatic_labels.sql:37-39` (pass-through) and `agg_chain_stablecoin_transfers.sql:329-355` (no-dim).

Forward path: the nextgen replacement is `gold_protocol_contracts` (see [`../nextgen_architecture/schema.md`](../nextgen_architecture/schema.md)) — no per-chain seeding has been done for provenance there yet either.

## Macro coverage status (Lens 1)

- Labels macro: **N/A** — provenance is in the default pass-through branch at `stablecoin_metrics_automatic_labels.sql:37-39`. No zeroing.
- Transfers macro: **N/A** — provenance is not in any explicit branch; falls through to the default ETH-style Flipside branch where it would error due to no source mapping at lines 431-447. Indicates provenance does NOT consume this macro; uses a different transfers path (likely custom model — to be confirmed by Samir or Joanna).

Forward-coverage: schema contract exists; no live methodology yet.

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
