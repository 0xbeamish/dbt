# Source data ingestion

**Purpose:** where do `contract_type='premint'` rows come from? What ingestion lane needs to exist (if any) to populate `gold_protocol_contracts` for EVM premint contracts?

**Source:** Samir Lens 4 — `~/farm-artemis-data/lumbergh/planning/2026-05-14-phase2-implementation-samir.md` §2.

---

## §1 — Today's coverage gap

Per Bolton's [`../nextgen_architecture/data_coverage_gaps.md`](../nextgen_architecture/data_coverage_gaps.md):

- **0 `contract_type='premint'` rows on EVM today.** All 16 premint rows in `gold_protocol_contracts.is_current=TRUE` are on Solana.
- **21 `contract_type='bridge'` rows across 5 chains.** Coverage is thin compared to legacy's per-chain leaf dim tables.

Meanwhile (verified via read-only Snowflake query on 2026-05-14):

- Ethena MintingV2 `0x5d3a1Ff2b6BAb83b63cd9AD0787074081a52ef34` IS in the dim on ethereum, but classified as `contract_type='treasury'` with `parent_contract_address='0x4c9edd…68b3'` (USDe).
- Tether "Un-released Supply" `0x5754284f345afc66a98fbb0a0afe71e0f007b949` — same pattern, `contract_type='treasury'`, parent USDT.
- crvUSD pegKeeper `0x9201da0D97CaAAff53f01B2fB56767C7072dE340` — `contract_type='treasury'`, subtype `pegkeeper`, parent crvUSD.

**Three patterns mapped to legacy `fact_ethereum_stablecoin_premint_addresses` already exist in the nextgen dim** — just under `contract_type='treasury'` instead of the (more correct) `contract_type='premint'`. Per Bolton's [`../nextgen_architecture/treasury_premint_semantic_alignment.md`](../nextgen_architecture/treasury_premint_semantic_alignment.md), the two values are semantically distinct (treasury = entity-controlled wallet; premint = address that received initial supply or hosts a protocol mint-burn module). The reclassification from `treasury` → `premint` is part of Option X Part 1.

---

## §2 — Where the new rows come from — Option X Part 1

Per [`../nextgen_architecture/option_x_recommendation.md`](../nextgen_architecture/option_x_recommendation.md) Part 1:

**Source:** `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv` (hand-curated seed).

**Initial scope:** Ethena MintingV2 single-row remediation (close Joanna's USDe drift) + full ETH sweep from legacy `ethereum.premint_addresses` (17 rows per Joanna's row-level trace).

**Mechanism:** seed-CSV additions, NOT a programmatic ingest. The seed → bronze → silver → gold lineage already exists in the dim pipeline. New rows arrive via dbt seed loading, not via a Dagster extract asset.

### Mirror source on the legacy side

The authoritative ETH premint list lives at [`../../../../models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql`](../../../../models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql) — a hand-curated dbt staging model with hardcoded `VALUES (...)` rows. Sample (verified on origin/main):

```sql
{{ config(materialized="table") }}
select contract_address, premint_address
from (
    values
        -- Un-released Supply
        ('0xdAC17F958D2ee523a2206206994597C13D831ec7', '0x5754284f345afc66a98fbb0a0afe71e0f007b949'),
        -- crvUSD pegKeeper (multiple entries)
        ('0xf939e0a03fb07f59a73314e73794be0e57ac1b4e', '0x9201da0D97CaAAff53f01B2fB56767C7072dE340'),
        ('0xf939e0a03fb07f59a73314e73794be0e57ac1b4e', '0xFb726F57d251aB5C731E5C64eD4F5F94351eF9F3'),
        -- ... (80 lines total) ...
        -- Ethena OFT address
        ('0x4c9EDD5852cd905f086C759E8383e09bff1E68B3', '0x5d3a1Ff2b6BAb83b63cd9AD0787074081a52ef34')
    )
```

For ETH Phase 1, the seed-CSV additions are a direct port of these entries into `protocol_contracts_seed.csv` with `contract_type='premint'`, `parent_contract_address=<token>`, plus `protocol_code` filled in.

### Per-chain inventory (Phase 2 sources)

Legacy has hand-curated staging tables for 16 chains:

| Chain | Premint dim | Bridge dim |
|-------|-------------|------------|
| aptos | ✅ | — |
| arbitrum | — | ✅ |
| avalanche | ✅ | — |
| celo | ✅ | — |
| **ethereum** | ✅ | ✅ |
| kaia | ✅ | — |
| katana | ✅ | — |
| near | ✅ | — |
| polygon | ✅ | — |
| sei | ✅ | — |
| solana | ✅ | — (already populated in nextgen via different path; see Bolton §3) |
| sui | ✅ | — |
| tempo | ✅ | — |
| ton | ✅ | — |
| tron | ✅ | ✅ |

Phase 2 expansion mirrors each chain's legacy staging table into the nextgen seed. Per Joanna's [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md) (PLACEHOLDER — Joanna fills), some chains may have additional premint patterns not yet in the legacy hand-curated set (Phase 2 surfacing).

---

## §3 — gokustats-back-end ingestion: NOT NEEDED for Phase 1

The premint/bridge dim tables are dbt-side seeds. There is NO upstream Dagster extract asset to wire. Adding a gokustats-back-end ingest would only be needed if:

- We move from hand-curated to programmatic discovery (e.g., scrape Etherscan / chain telemetry for "addresses with large minted-balance inflow" and surface as candidates).
- A future seed governance model decides external sourcing (e.g., a label registry API).

Neither is in Phase 1 scope. **Zero gokustats-back-end PR for the premint fold-in.**

---

## §4 — Seed governance — who maintains the rows?

Bolton's open question (synthesis Q4): **who maintains the premint rows on an ongoing basis?**

Three answer shapes:

1. **Operator (data fleet seed-PR workflow):** any analyst spots a missing premint contract, opens a seed-CSV PR, Chris merges. Today's model for `fact_<chain>_stablecoin_premint_addresses.sql` — the legacy hand-curated tables have been maintained this way.
2. **Engineering fleet (programmatic sync):** a Dagster job that periodically syncs from a label source (Etherscan APIs, on-chain heuristics, third-party label feeds). Requires new ingestion lane.
3. **Hybrid:** programmatic for the easy cases (e.g., contracts with `Mint` / `Burn` events trivially identifiable), operator for the long tail.

For Phase 1, **#1 (operator-driven)** is the simplest path and matches existing legacy convention. Phase 2 could revisit if scale demands it.

Out of scope for Lens 4 to ratify — surface to Lumbergh + Chris.

---

## §5 — gold_protocol_contracts is downstream of seed → silver → gold

The dim lineage (for context):

```
RAW.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS_SEED (seed)
   ↓
SILVER.PROTOCOLS_METADATA.protocol_contracts (incremental)
   ↓
GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS (incremental, SCD2)
```

New seed rows propagate through `dim_chains_metadata` + `silver_protocol_contracts` + `gold_protocol_contracts` materializations. The dim refresh path is the existing `daily_nextgen_protocol_contracts_job` Dagster job chain — already wired, already running. New seed rows automatically flow through on next refresh.

**No new orchestration lane.** The existing dim pipeline handles seed additions natively.

---

## §6 — Out-of-scope flags

- **Bridge_addresses ingestion for non-ETH chains.** Legacy has 3 chains with bridge dim tables (`fact_<chain>_stablecoin_bridge_addresses.sql` for ethereum, arbitrum, tron). For ETH legacy parity, bridge_addresses is declared as a dep but UNUSED in the ETH branch of `agg_chain_stablecoin_transfers` ([`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md) PLACEHOLDER — Peter fills). For ETH Phase 1, bridge_addresses is not in scope. Phase 2 chain expansion may revisit.
- **Solana premint already in dim.** Per Bolton's data coverage doc, all 16 EVM-side premint rows = 0; all 16 = Solana. SVM premint coverage is unrelated to this EVM fold-in.
- **Programmatic premint discovery.** Future engineering-fleet exploration, not in Phase 1 + 2 scope.

---

## Cross-references

- [`minimal_parity_cube_fix.md`](minimal_parity_cube_fix.md) — what the dim coverage enables on the parity cube side.
- [`../nextgen_architecture/option_x_recommendation.md`](../nextgen_architecture/option_x_recommendation.md) Part 1 — seed-CSV mechanics.
- [`../nextgen_architecture/data_coverage_gaps.md`](../nextgen_architecture/data_coverage_gaps.md) — empirical row counts.
- [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md) — legacy per-chain premint/bridge inventory (Peter PLACEHOLDER).
- [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md) — Joanna's cross-chain peg inventory (PLACEHOLDER).
