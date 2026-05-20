# SVM (Solana) — Metrics Pipeline Migration State

**Classification**: Coverage gap, not deliberate exclusion. SVM is not in the nextgen metrics pipeline yet. Legacy is the authoritative source.

---

## Current State

### Legacy pipeline (authoritative)

Solana stablecoin metrics run entirely through the legacy `dbt/models/` path:

| Table | Description | Status |
|---|---|---|
| `SOLANA.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS` | 6.7B rows, ~477 GB | Production, daily refresh |
| `SOLANA.PROD_CORE.EZ_STABLECOIN_METRICS_BY_CURRENCY` | ~14K rows | Production |
| `PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS_SILVER` | 183B total rows, ~6.7B are `chain='solana'` | Production, 31 downstream consumers |

The legacy breakdown table feeds all frontend-facing aggregations: daily/weekly/monthly breakdowns by chain, symbol, category, and application. Solana stablecoin data on the frontend today comes entirely from this path.

### Nextgen pipeline (cube established, QH wiring pending)

The enriched view chain feeds a per-VM metrics cube that mirrors the EVM shape, but without QH comparison wiring or a frontend consumer yet:

```
fact_svm_stablecoin_token_transfers (view)
    ↓
vw_svm_stablecoin_token_transfers_enriched (view, 37 columns)
    ↓
vw_svm_stablecoin_token_transfers_labeled (view)
    ↓
agg_daily_svm_token_transfer_metrics (cube, METRICS.SVM.daily_token_transfer_metrics)
    ↓
[no QH comparison rows, no frontend consumer yet]
```

`models/metrics/svm/cubes/agg_daily_svm_token_transfer_metrics.sql` mirrors the column shape of `agg_daily_evm_token_transfer_metrics`. Per its header comment, release/deposit volume columns are emitted as 0 because SVM has no treasury/bridge `protocol_contracts` classification populated yet — schema parity is preserved but the supply-impact semantics are stub-zero.

No QH comparison view exists for Solana on the nextgen side (no `vw_comparison_*` row references the SVM cube). The legacy `SOLANA.PROD_CORE.EZ_STABLECOIN_*` tables remain the authoritative production source.

The SVM warehouses are provisioned and ready (`NEXTGEN_SOLANA_SMALL` through `NEXTGEN_SOLANA_2XL`, provisioned 2026-04-15 per `nextgen_dbt/CLAUDE.md`).

### Partial Phase 3/4 semantics already built

`vw_svm_stablecoin_token_transfers_enriched` already carries partial flag columns:

| Column | Type | Semantics |
|---|---|---|
| `is_from_reserve_address` | BOOLEAN | Legacy-style: `contract_type IN ('treasury', 'premint')` via LEFT JOIN to protocol_contracts |
| `is_to_reserve_address` | BOOLEAN | Same, to_address side |
| `is_supply_increase_mint` | BOOLEAN | `transfer_category = 'mint'` (ERC20/SPL mint semantic) |
| `is_supply_increase_release` | BOOLEAN | EXISTS on crosswalk (protocol_contracts_token_relationships) |
| `is_supply_decrease_burn` | BOOLEAN | `transfer_category = 'burn'` |
| `is_supply_decrease_deposit` | BOOLEAN | EXISTS on crosswalk |

**Missing Phase 4 columns** (the NOT EXISTS-based circulating flags):
- `is_from_address_circulating`
- `is_to_address_circulating`

These are the columns that EVM Phase 3 (PR #4804) and NEARVM Phase 4 (PR #4813) established. SVM has not been extended with these yet.

---

## Crosswalk State for SVM

### Issuer-held entries (16, all `token_issuer_held`)

The crosswalk (`gold_protocol_contracts_token_relationships`) has 16 Solana entries, all issuer-controlled treasury/reserve token accounts:

| Stablecoin | Seeded addresses | Notes |
|---|---|---|
| USDC (`EPjFWdd5...`) | 8 addresses | Circle operations, reserves, shared treasury |
| USDT (`Es9vmFrz...`) | 3 addresses | Tether USDT operations and treasury |
| EURC (`HZwqbKZw...`) | 3 addresses | Circle EURC operations, reserve, mint authority |
| AUSD (`AUSD1jcc...`) | 2 addresses | Agora AUSD mint authority and treasury |

These are SPL token account addresses (ATAs) that the respective issuers control — they serve the same role as EVM treasury addresses in the existing crosswalk. All typed as `premint` in `gold_protocol_contracts` (confirmed `is_current=true`); `premint` is in `scrubbed_exclusion_contract_types()`.

### Bridge entries: NONE

There are no `token_bridge_lock` or `token_wrap_mint` crosswalk entries for Solana. Bridge-minted stablecoin supply on Solana (Wormhole/Portal USDC, Portal USDT, Allbridge, and other bridge programs) is completely absent from the exclusion dim.

This is the primary gap preventing a correct Phase 4 NOT EXISTS circulating semantic for SVM. The legacy reserve-address flags (`is_from_reserve_address` / `is_to_reserve_address`) cover issuer-held addresses but not bridge authority programs.

---

## NOT EXISTS Pattern Compatibility

The Phase 3/4 NOT EXISTS anti-join pattern used for EVM and NEARVM is compatible with Solana's address model, with one important note:

Solana `FACT_TOKEN_TRANSFERS` (sourced from Flipside) exposes `from_address` and `to_address` as **SPL token account (ATA) addresses**, not wallet owner addresses. The 16 issuer-held crosswalk entries are themselves ATA-level addresses (specific token accounts that Circle/Tether/Agora operate). The NOT EXISTS join therefore works at the correct grain for the issuer-held case:

```sql
-- Pattern works for SVM issuer-held exclusions
NOT EXISTS (
    select 1
    from gold_protocol_contracts_token_relationships pctr
    inner join gold_protocol_contracts pc_ex
        on pc_ex.artemis_chain_id = pctr.contract_artemis_chain_id
        and pc_ex.contract_address = pctr.contract_address
        and pc_ex.is_current = true
    where pctr.contract_address = lower(tt.from_address)  -- ATA-level: works
    and pctr.linked_token_address = lower(tt.contract_address)  -- mint-level: works
    and pc_ex.contract_type in {{ scrubbed_exclusion_contract_types() }}
    and pctr.relationship_type in {{ scrubbed_exclusion_relationship_types() }}
)
```

**The pattern does NOT work for bridge exclusions until bridge PDA entries are added.** Bridge authority program accounts (Wormhole token bridge PDAs, Allbridge program accounts, etc.) are not in the crosswalk; transfers to/from those accounts pass the NOT EXISTS check silently.

---

## Phase 4 SVM PR — Prerequisites

The Phase 4 SVM PR (adding `is_from_address_circulating` / `is_to_address_circulating` to `vw_svm_stablecoin_token_transfers_enriched`) should satisfy three prerequisites before firing:

### 1. Bridge crosswalk entries (blocking)

Add Wormhole/Portal and other material bridge program PDAs to `protocol_contracts_token_relationships_seed.csv` as `token_wrap_mint` entries, with corresponding `bridge` contract_type entries in `protocol_contracts_seed.csv`. The NEARVM Phase 4 pattern (PR #4813) is the direct template: `omft.near` and `factory.bridge.near` added as bridge mint authorities, each with `token_wrap_mint` relationship type.

For SVM, the equivalent entries cover at minimum:
- Wormhole Portal USDC (Solana-side mint distinct from native Circle USDC)
- Wormhole Portal USDT (Solana-side mint distinct from native Tether USDT)
- Other material bridge programs by TVL

Without this gate, `is_from_address_circulating` / `is_to_address_circulating` will silently overstate circulating supply by the bridge-minted amount — an incorrect semantic from day 1 that propagates once the metrics cube is established.

### 2. SVM metrics cube establishment (DONE — QH wiring still pending)

`agg_daily_svm_token_transfer_metrics` exists at `models/metrics/svm/cubes/` and mirrors the EVM cube shape. The cube emits the supply-impact volume columns as `0` because SVM lacks the populated treasury/bridge protocol_contracts classification needed to compute them — this is the stub-zero semantic until prerequisite #1 (bridge crosswalk) lands.

**Still missing for parity wiring:**
- No `vw_comparison_*` view sources the SVM cube → no QH parity test exists.
- No frontend consumer is wired to the cube output yet.

Warehouse sizing for first full-refresh: the Solana Flipside source has ~16.4B stablecoin transfer rows. Full-refresh at `NEXTGEN_SOLANA_XL` (the dynamic_warehouse_prehook upper bound) is the starting point; escalate to `NEXTGEN_SOLANA_2XL` if spill exceeds ~100 GB local.

### 3. ATA address model empirical confirmation (lightweight)

Confirm that the 16 issuer-held crosswalk addresses appear as `from_address` or `to_address` in actual rows of `GOLD.SVM.FACT_STABLECOIN_TOKEN_TRANSFERS`. A COUNT with WHERE `from_address IN (...)` against a recent date window is sufficient. If 0 rows match, the address grain of the Flipside source diverges from the crosswalk — this would require upstream investigation before Phase 4 can fire correctly.

---

## Recommended Nextgen Path

The recommended migration sequence for SVM stablecoin metrics:

**Phase A — Foundation** (can run in parallel):
- A1: Enumerate and validate bridge PDA addresses (Wormhole, Allbridge, other material bridges) — seed as `token_wrap_mint` in the crosswalk
- A2: Confirm ATA address model compatibility empirically (COUNT check on the 16 existing issuer-held addresses)

**Phase B — Phase 4 SVM PR**:
- Add `is_from_address_circulating` / `is_to_address_circulating` via NOT EXISTS to `vw_svm_stablecoin_token_transfers_enriched`, mirroring EVM Phase 3 / NEARVM Phase 4 pattern
- Requires Phase A complete

**Phase C — Metrics cube** (cube DONE, wiring PENDING):
- ✅ `agg_daily_svm_token_transfer_metrics` established at the same grain as the EVM cubes
- 📋 Wire SVM into QH comparison (no `vw_comparison_*` view sources the SVM cube yet)
- Warehouse: `NEXTGEN_SOLANA_SMALL` incremental, `NEXTGEN_SOLANA_XL` full-refresh (dynamic_warehouse_prehook, same pattern as EVM)

**Phase D — Legacy sunset gate**:
- Parity comparison against `SOLANA.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS`
- 30-day soak per project sunset policy
- Legacy retirement only after parity gate passes and QH comparison is clean

---

## Open Questions for Ratify

1. **Bridge PDA enumeration scope**: Which bridges constitute "material" for Solana stablecoin circulating supply? Wormhole/Portal is clearly in scope. Allbridge, DeBridge, Mayan — materiality threshold for crosswalk inclusion vs ignoring?

2. **Native vs bridged in scope definition**: The SVM enriched view includes `is_supply_increase_release` / `is_supply_decrease_deposit` flags already. Should the Phase 4 SVM PR align the supply impact flags with the NOT EXISTS pattern (matching Phase 4 EVM), or retain the existing EXISTS-based logic?

3. **transfer_classification migration timing**: The current `transfer_classification` column uses legacy `contract_type IN ('treasury', 'premint')` — Phase 5 migration to crosswalk-based classification is deferred. Should Phase B (Phase 4 SVM PR) also advance `transfer_classification` to crosswalk-based, or keep the Phase 5 deferral consistent with the EVM timeline?

4. **Metrics cube grain**: The EVM metrics cubes operate at `(block_date, artemis_chain_id, contract_address, labeled_transfer_type)` grain. For SVM, `contract_address` maps to SPL token mint address — same grain is structurally valid. Confirm no SVM-specific grain exception before building the cube schema.

5. **ATA address grain for DAU metrics**: EVM `unique_senders` / `unique_receivers` counts wallet addresses (EOAs). SVM `from_address` / `to_address` are ATA addresses (each wallet has one ATA per token). DAU counted at ATA grain overstates unique wallets by 1:1 only if each wallet has exactly one ATA per token — typically true but not guaranteed for older or manually created accounts. Flag for metrics definition ratify before publishing SVM DAU.

---

## Cross-references

- NEARVM Phase 4 PR (#4813) — bridge mint authority pattern reference (`token_wrap_mint`, `omft.near`, `factory.bridge.near`)
- `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md` — composite FK discipline, crosswalk conventions, surrogate-key hazard envelope
- `nextgen_dbt/models/core/svm/` — SVM fact model implementations
- `nextgen_dbt/CLAUDE.md` — SVM warehouse tier table (`NEXTGEN_SOLANA_*`)
- `nextgen_dbt/macros/comparison/scrubbed_exclusion_contract_types.sql` — exclusion type IN-list definition
- `nextgen_dbt/macros/comparison/scrubbed_exclusion_relationship_types.sql` — exclusion relationship IN-list definition
