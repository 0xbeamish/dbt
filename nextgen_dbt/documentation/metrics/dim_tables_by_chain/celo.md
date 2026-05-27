# Dim tables — celo

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for celo.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage — both filled. Hygiene closure (2026-05-25) via `/expand-stablecoin-universe celo` — see § "Tether Treasury protocol_code hygiene correction (2026-05-25)" below.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_CELO_STABLECOIN_PREMINT_ADDRESSES` | 1 | [`../../../../models/staging/celo/fact_celo_stablecoin_premint_addresses.sql`](../../../../models/staging/celo/fact_celo_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `0x48065fbbe25f71c9282ddf5e1cd6d6a887483d5e` | USDT | Tether | 1 | `0x5754284f345afc66a98fbb0a0afe71e0f007b949` | premint |

## Notes

USDT on Celo uses Tether-treasury-style premint. Sample address shared with Avalanche/Kaia USDT.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_CELO_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna)..

## Macro coverage status (Lens 1)

- Labels macro: **YES** — `stablecoin_metrics_automatic_labels.sql:31` premint-only elif (`celo`).
- Transfers macro: **YES** — `agg_chain_stablecoin_transfers.sql:290` celo/kaia/aptos/sei/katana/near branch.

Symmetric coverage; no asymmetry.

Note: celo also has cUSD + cEUR native stablecoins but those do NOT have premint addresses registered. The ~45% address-capture pattern observed for celo is driven by native cUSD/cEUR holders — not by premint dim coverage gaps.

## Tether Treasury protocol_code hygiene correction (2026-05-25)

Single Phase 1.5 H1.1 (same-address-cross-chain match) correction landed:

| Address | Linked token | Column | Before | After | Inference path |
|---|---|---|---|---|---|
| `0x5754284f345afc66a98fbb0a0afe71e0f007b949` | `0x48065fbbe25f71c9282ddf5e1cd6d6a887483d5e` (USDT) | `protocol_code` | `unknown` | `tether` | Rule H1.1 — same-address-cross-chain match against ethereum + avalanche + kaia `tether`. HIGH confidence. |
| (same row) | (same row) | `description` | `Un-released Supply` | `Tether Treasury - USDT un-released supply on celo` | Rule H2 — mirrors kaia / avalanche / ethereum convention now that protocol_code is known. |

The cross-chain pattern was already noted in this file's "Notes" section pre-correction ("Sample address shared with Avalanche/Kaia USDT") — the correction makes the protocol_code reflect that semantic. PR #5182 closed the parallel kaia gap; this PR closes the celo gap.

Attribute-only edit on non-surrogate columns — `(chain, vm_type, contract_address)` untouched, so bronze re-derives the same `artemis_protocol_contract_id` and silver emits a clean new SCD2 version (prior `unknown` row demoted to `is_current=FALSE`).

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
