# Treasury vs Premint Semantic Alignment

> **⚠️ Status (2026-05-20):** The semantic claim ("treasury and premint are distinct in schema but functionally equivalent for parity logic") is preserved by the Phase 3 Option B implementation: `scrubbed_exclusion_contract_types()` includes BOTH `'treasury'` and `'premint'` (plus `'bridge'`, `'peg_stability_mechanism'`, `'wrapper'`). The original "Option X Part 2" 5-site predicate-extension recommendation has been **superseded** by the macro-driven Phase 3 anti-join (PR #4804). The originally-flagged Ethena MintingV2 anchor row has been partially corrected — see [`ethena_mintingv2_misclassification.md`](ethena_mintingv2_misclassification.md). For the canonical implementation, see [`../decisions/2026-05-19-phase3-option-b-two-filter-antijoin.md`](../decisions/2026-05-19-phase3-option-b-two-filter-antijoin.md).

**Purpose:** distinct in schema, functionally equivalent for parity logic, implementation pattern (refined Option X — historical; superseded by Phase 3 Option B).

**Source:** synthesis chat — Lumbergh ratify in response to Chris's ratify ("are treasury and premint the same thing?"). Cross-links: [`option_x_recommendation.md`](option_x_recommendation.md), [`ethena_mintingv2_misclassification.md`](ethena_mintingv2_misclassification.md), [`cross_vm_filter_inconsistency.md`](cross_vm_filter_inconsistency.md).

---

## §1 — The semantic distinction (schema level)

The three relevant `contract_type` values in `gold_protocol_contracts` are first-class siblings, semantically distinct:

| Value | Meaning |
|---|---|
| `treasury` | Entity-controlled wallet — a protocol-owned address that holds tokens (e.g., Circle reserve wallet, an issuer's holding account). |
| `premint` | Address that received initial token supply at creation, or that mints/burns tokens through a protocol-level minting module (e.g., Tether's treasury-as-issuer, Ethena's MintingV2 module, Curve's LLAMMA controllers). |
| `bridge` | Cross-chain bridge contract — locks tokens on the source chain when supply moves to a destination chain (e.g., Stargate, LayerZero OFT, Wormhole). |

All three are valid values in the `contract_type` enum, declared at [`../../../models/dimensions/protocol_contracts/gold/schema.yml`](../../../models/dimensions/protocol_contracts/gold/schema.yml) lines 90-94:

```yaml
- name: contract_type
 description: "Level 1 classification - What the contract IS (token, bridge, treasury, pool, router, vault, lending_pool, staking, governance, factory, nft, fee_collector, multisig, peg_stability_mechanism, premint, infrastructure, other)"
 tests:
 - accepted_values:
 values: ['token', 'bridge', 'treasury', 'pool', 'router', 'vault', 'lending_pool', 'staking', 'governance', 'factory', 'nft', 'fee_collector', 'multisig', 'peg_stability_mechanism', 'premint', 'infrastructure', 'other']
```

The distinction is real for analysts: a treasury reflects "who controls the supply"; a premint reflects "where the supply was created"; a bridge reflects "how supply moves between chains." These three can describe the same on-chain address in different framings (a protocol's mint-burn module IS a treasury that ALSO mints/burns), but the canonical primary classification differs by which semantic the address most strongly represents.

---

## §2 — The empirical collapse on EVM

Schema permits the distinction; **EVM data doesn't currently use it.**

### Coverage gap

Query (read-only Snowflake):

```sql
SELECT chain, COUNT(*) AS row_count
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
WHERE contract_type='premint' AND is_current=TRUE
GROUP BY chain;
```

Result: **16 premint rows, all on Solana.** Zero rows on Ethereum or any other EVM chain. See [`data_coverage_gaps.md`](data_coverage_gaps.md) for the full coverage matrix vs legacy's per-chain dim tables.

### Specific anchor — Ethena MintingV2 on Ethereum

`0x5d3a1ff2b6bab83b63cd9ad0787074081a52ef34` is conceptually premint (per the USDe row-level trace — Ethena's MintingV2 module that issues USDe). Legacy `ethereum.premint_addresses` lists this address.

In `gold_protocol_contracts`, the Ethereum row is classified as `contract_type='treasury'` (under `protocol_code='unknown'`). The same address on mantle / plasma / hyperevm is classified differently — as the USDe token itself, `protocol_code='ethena', contract_type='token'`:

| chain | protocol_code | contract_type | contract_subtype | asset_class | token_symbol |
|---|---|---|---|---|---|
| ethereum | **unknown** | **treasury** | treasury | (NULL) | (NULL) |
| mantle | ethena | token | erc20 | stablecoin | USDe |
| plasma | ethena | token | erc20 | stablecoin | USDe |
| hyperevm | ethena | token | erc20 | stablecoin | USDe |

The Ethereum row's `contract_type='treasury'` is the empirical pattern for EVM-side premint analogues: nextgen has classified them as `treasury` (or sometimes left them missing), instead of using the dedicated `premint` value. See [`ethena_mintingv2_misclassification.md`](ethena_mintingv2_misclassification.md) for the single-row remediation detail.

### Cross-VM filter inconsistency

The empirical collapse compounds at the consumer-side predicate. EVM enriched view filters use `IN ('treasury', 'bridge')`; MoveVM and SVM enriched views use `IN ('treasury', 'premint')`. Two different conventions, same dim.

Sites in EVM that never reference `'premint'`:

- [`../../../models/core/evm/vw_evm_token_transfers_enriched.sql`](../../../models/core/evm/vw_evm_token_transfers_enriched.sql) lines 87, 96, 123, 129
- [`../../../models/core/evm/vw_evm_address_balances_enriched.sql`](../../../models/core/evm/vw_evm_address_balances_enriched.sql) line 64

Sites in MoveVM/SVM that use `'premint'`:

- [`../../../models/core/movevm/vw_movevm_stablecoin_token_transfers_enriched.sql`](../../../models/core/movevm/vw_movevm_stablecoin_token_transfers_enriched.sql) lines 84-106
- [`../../../models/core/svm/vw_svm_stablecoin_token_transfers_enriched.sql`](../../../models/core/svm/vw_svm_stablecoin_token_transfers_enriched.sql) lines 75-76

See [`cross_vm_filter_inconsistency.md`](cross_vm_filter_inconsistency.md) for the full grep + recommended predicate-extension fix.

---

## §3 — Functional equivalence for parity logic

For the purpose of legacy-parity computation, **`treasury`, `premint`, and `bridge` all play the same role**: addresses whose token supply shouldn't count as circulating, and whose transfers should be tagged as mint or burn rather than as regular volume.

Legacy enforces this via two coordinated transformations against per-chain `fact_<chain>_stablecoin_premint_addresses` + `fact_<chain>_stablecoin_bridge_addresses` dim tables (see [`../legacy_methodology/supply_zeroing.md`](../legacy_methodology/supply_zeroing.md) + [`../legacy_methodology/transfer_tagging.md`](../legacy_methodology/transfer_tagging.md)):

- **Supply side:** `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39` CASE-WHEN-zeroes `stablecoin_supply` for rows whose `address` matches any premint or bridge address. Both dim types feed the same `WHERE address IN (. .)` predicate.
- **Transfer side:** `macros/stablecoins/agg_chain_stablecoin_transfers.sql:379-425` (ETH branch) tags `is_mint` / `is_burn` for premint matches and `is_bridge_mint` / `is_bridge_burn` for bridge matches, then zeroes `transfer_volume` on any tagged mint/burn row. Both classifications flow through the same downstream `WHERE transfer_volume > 0` filter.

Treasury is functionally absorbed into the same role downstream via nextgen's existing `vw_evm_token_transfers_enriched.sql:87` predicate: `pc_from.contract_type in ('treasury', 'bridge')` already produces `is_supply_increase_release` for treasury senders. The role separation between "treasury" and "premint" is a schema-level analyst-facing distinction; for parity logic the cube doesn't need to distinguish them.

**Implication:** the parity cube can apply ONE uniform predicate that treats all three classifications equivalently. The dim's enum distinction is preserved for analyst semantic fidelity; the consumer collapses the distinction for parity purposes.

---

## §4 — Implementation pattern (refined Option X)

Four parts, mirroring the Option X recommendation in [`option_x_recommendation.md`](option_x_recommendation.md), refined with the treasury/premint alignment learning:

### Part 1 — Keep the enum distinct in schema

`contract_type` retains `'treasury'`, `'premint'`, `'bridge'` as distinct values. Don't collapse them into a single `'is_reserve_address'` boolean. The distinction is useful for analysts who care about the difference (e.g., "show me protocols where the issuer is the treasury vs where there's a separate minter").

No schema change needed.

### Part 2 — Populate `'premint'` values for EVM where they belong

Seed-PR additions to [`../../../models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`](../../../models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv):

- Reclassify Ethena MintingV2 on Ethereum from `(unknown, treasury)` → `(ethena, premint)` — see [`ethena_mintingv2_misclassification.md`](ethena_mintingv2_misclassification.md).
- Migrate the 17 ethereum premint addresses from legacy `ethereum.premint_addresses` (Peter Lens 1 inventory, see [`../dim_tables_by_chain/ethereum.md`](../dim_tables_by_chain/ethereum.md)) into nextgen seed with `contract_type='premint'` + correct `protocol_code`.
- Extend to other EVM chains as their legacy premint dims map across (Lens 3 chain inventory in [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)).

### Part 3 — Extend consumer predicate to treat the three uniformly

Update EVM enriched view predicates from `IN ('treasury', 'bridge')` → `IN ('treasury', 'bridge', 'premint')` at all 5 sites listed in [`cross_vm_filter_inconsistency.md`](cross_vm_filter_inconsistency.md). Brings EVM into alignment with MoveVM/SVM convention.

After the extension, the cube + the enriched views treat `('treasury', 'bridge', 'premint')` uniformly for `is_supply_increase_release` / `is_supply_decrease_deposit` / sibling supply-impact flags.

### Part 4 — Mirror legacy's supply-zeroing + transfer-tagging logic inside the parity cube

For the parity cube ([`../../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql`](../../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql) and siblings), add a CASE-WHEN supply-zeroing layer + transfer mint/burn tagging that JOINs to `gold_protocol_contracts` and treats `contract_type IN ('treasury', 'bridge', 'premint')` as the predicate. The join site is already wired upstream via `vw_evm_token_transfers_labeled` — the parity cube's existing `legacy_all_filter` macro plumbs through there. The new logic adds:

1. Zero `transfer_volume_usd` rows where FROM is a treasury/bridge/premint address (mirrors `agg_chain_stablecoin_transfers.sql:379-425` ETH-branch mint logic — see [`../legacy_methodology/transfer_tagging.md`](../legacy_methodology/transfer_tagging.md)).
2. Zero rows where TO is a treasury/bridge/premint address (mirrors burn logic).
3. Sum-additive metrics (transfer_volume, transfer_count) drop the zeroed rows downstream via the existing `WHERE amount_usd_legacy > 0` filter in `legacy_all_filter`.

This is the mirror-legacy-inside-the-cube path that closes the +29.64% USDe drift (and the structural ~+4-12% drift for crvUSD / USDT / bridges per Joanna Lens 3 — see [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)).

---

## §5 — Open question (pending Chris ratify)

**Bootstrap data source for the new premint rows — legacy dim as one-time seed input vs scratch-curated nextgen-native?**

Two paths, each with trade-offs:

| Path | Pros | Cons |
|---|---|---|
| **Legacy-dim-as-seed:** one-time migration from `fact_<chain>_stablecoin_premint_addresses` + `bridge_addresses` (17 chains, 19 table entries per Joanna Lens 3 inventory) → nextgen seed rows | Fast bootstrap; captures the existing legacy coverage in one sweep; auditable diff against legacy | Inherits legacy's asymmetries (per Peter Lens 1 §9: sei/avalanche/polygon/arbitrum classification gaps); couples nextgen to a legacy snapshot |
| **Scratch-curated nextgen-native:** operator curates each premint row in `protocol_contracts_seed.csv` based on current on-chain + protocol knowledge | Clean architecture; no legacy coupling; gives reviewers a moment to fix asymmetries during curation | Slow bootstrap; per-protocol research overhead; risks under-coverage at v1 ship |

Recommended hybrid: **bootstrap from legacy dim as a seed input** to capture coverage fast, then **fix-on-fold-in for the 4 known asymmetries Peter identified** (sei, avalanche, polygon, arbitrum) during the bootstrap commit. Captures the legacy universe + corrects the known bugs in one PR rather than two.

This decision sequences with the M/F/H synthesis fork below — surface to Chris ratify before locking the seed PR scope.

## §6 — Implications for the M/F/H synthesis fork

Per Peter's asymmetry verification (Lens 1 §9 — see [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md), three architectural paths for the bootstrap question:

| Path | Shape | Status |
|---|---|---|
| **(M) Mirror Verbatim** with runtime joins to legacy dim | parity cube JOINs `fact_<chain>_stablecoin_*_addresses` at runtime | **REJECTED by Chris** — couples nextgen runtime to legacy dim |
| **(F) Fix-on-Fold-in** implemented via nextgen assets | seed-PR migration from legacy dim → nextgen `gold_protocol_contracts` + cube applies via the dim JOIN | **PRIMARY PATH** — aligns with the nextgen retire-flag pattern + dim-driven architecture per Bolton SCD2 work |
| **(H) Hybrid** — mirror parity_v1 + fix legacy separately | ship parity_v1 mirroring legacy verbatim, then deprecate legacy in a separate workstream | **OPEN, not primary** — Chris-acknowledged but not the recommended path |

Option F is the path. The implementation pattern in §4 above operationalizes Option F: data migration into `gold_protocol_contracts` (Part 2) + consumer predicate extension (Part 3) + parity cube fold-in (Part 4) — all nextgen-native, no runtime legacy joins.

Asymmetry handling under Option F:

- **sei** (premint not in labels-macro elif → $897 fake supply leak): fix on fold-in by including sei premint in nextgen seed.
- **avalanche** (premint in labels but not transfers macro → ~$361M/month fake transfer volume on USDT): fix on fold-in by including avalanche premint in nextgen seed + ensure consumer predicate covers it.
- **polygon** (latent bug — no current impact): fix on fold-in for forward correctness.
- **arbitrum** ($3.75B fake supply + $6.52B/month fake transfer volume on USDC bridge): fix on fold-in by populating arbitrum bridge classification in nextgen seed + ensuring labels-macro-equivalent logic applies.

Net effect of fix-on-fold-in: parity cubes are MORE correct than legacy. Deliberate divergence; Chris ratify required before locking the spec (already partial-ratified via Option F selection per ratified design).

---

## §7 — Cross-references

- [`schema.md`](schema.md) — gold_protocol_contracts schema inventory.
- [`data_coverage_gaps.md`](data_coverage_gaps.md) — quantified EVM coverage gap (0 premint rows on EVM today).
- [`ethena_mintingv2_misclassification.md`](ethena_mintingv2_misclassification.md) — single-row anchor case for USDe.
- [`cross_vm_filter_inconsistency.md`](cross_vm_filter_inconsistency.md) — EVM vs MoveVM/SVM consumer-predicate divergence.
- [`option_x_recommendation.md`](option_x_recommendation.md) — base Option X 3-part fix; this doc refines it with the treasury/premint alignment.
- [`../legacy_methodology/supply_zeroing.md`](../legacy_methodology/supply_zeroing.md) — legacy supply-zeroing path.
- [`../legacy_methodology/transfer_tagging.md`](../legacy_methodology/transfer_tagging.md) — legacy transfer-tagging path.
- [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) — Peter's 4 asymmetries.
- [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md) — Joanna's empirical drift correlation.
- [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md) — 17-chain legacy dim inventory.
- [`../synthesis/open_questions.md`](../synthesis/open_questions.md) — the bootstrap data-source question is appended here for cross-fleet synthesis.
- Source: synthesis chat — Lumbergh ratify in response to Chris's ratify ("are treasury and premint the same thing?"); ratified for inclusion in this doc per ratified design.
