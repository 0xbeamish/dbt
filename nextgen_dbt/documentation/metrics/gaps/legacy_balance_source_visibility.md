# Legacy balance source visibility

LEGACY stablecoin balance state for a subset of chains is read directly from vendor pre-aggregations (Flipside `ez_balances_*_daily`, SONARX balance snapshots, Dune transfer aggregations) whose transformation logic is opaque to this repo. For those chains, a LEGACY-vs-nextgen parity diff cannot be crisply explained from in-repo code — only the magnitude of the divergence is observable, not its mechanism.

## Why this matters

The parity surfaces in `models/quality_hub/comparison/` compare LEGACY metrics against the nextgen rebuild. For each diverging value pair, the standard parity-debug path is:

1. Identify the macro / SQL transformation upstream of the LEGACY value.
2. Identify the corresponding nextgen logic.
3. Diff the two; the delta is explainable as a specific transformation choice.

This path only works when the LEGACY transformation lives in this repo. When LEGACY reads `<CHAIN>_FLIPSIDE_BALANCES.ez_balances_erc20_daily.balance` directly into a fact table without any in-repo transformation, the "LEGACY logic" is whatever Flipside computed — there is no macro to inspect. Parity becomes a number, not a story.

## Classification convention

For each LEGACY-supported chain, the `to_address` balance computation path is classified by tracing the `stablecoin_balances` macro (`macros/stablecoins/stablecoin_balances.sql`) down through any intermediate `fact_<chain>_address_balances*` and `fact_<chain>_address_credit/debit*` models to the ultimate SQL source.

**VISIBLE** — the balance is computed in-repo by summing per-address credits minus debits, where the credit/debit tables themselves are derived from a `fact_<chain>_token_transfers` model that decodes transfer events from `fact_<chain>_decoded_events`. The full transformation is owned in this repo, even when the underlying raw events come from a vendor. A parity diff against nextgen on a VISIBLE chain can be traced to a specific macro decision.

**FLIPSIDE-DIRECT** — the balance is read straight from a Flipside pre-aggregation (`ez_balances_erc20_daily` for ETH; `ez_token_transfers` / `ez_native_transfers` for the Flipside-EZ family routed through the `address_credits` macro). Flipside's transformation between raw events and the EZ surface is the load-bearing logic for LEGACY supply.

**VENDOR-DIRECT** — the balance is read from a non-Flipside vendor surface (SONARX `token_balances`, Dune transfer aggregations, Flipside `fact_token_balances` / `fact_transfers` consumed without an in-repo transformation step). Same opacity property as FLIPSIDE-DIRECT.

Pass-through models that re-select from a vendor source without material transformation do **not** count as VISIBLE. The presence of a `fact_<chain>_*` file in this repo is necessary but not sufficient — the file must contain transformation logic that materially affects the output.

## Per-chain classification — balance path

The `stablecoin_balances` macro routes per-chain to one of three intermediate balance-source patterns. The resolved upstream lineage and classification for each LEGACY chain follows.

| Chain | Balance model | Macro path | Resolved source | Classification |
|---|---|---|---|---|
| ethereum | `fact_ethereum_address_balances_by_token` | `address_balances_with_flipside_ez("ethereum")` | `ETHEREUM_FLIPSIDE_BALANCES.ez_balances_erc20_daily` + `ez_balances_native_daily` (with in-repo MakerDAO VAT and genesis ETH overlays) | **FLIPSIDE-DIRECT** |
| arbitrum | `fact_arbitrum_address_balances_by_token` | `address_balances("arbitrum")` → credit/debit-by-token → `address_credits("arbitrum")` | `ARBITRUM_FLIPSIDE.ez_token_transfers` + `ez_native_transfers` | **FLIPSIDE-DIRECT** |
| optimism | `fact_optimism_address_balances_by_token` | same as arbitrum | `OPTIMISM_FLIPSIDE.ez_token_transfers` + `ez_native_transfers` | **FLIPSIDE-DIRECT** |
| polygon | `fact_polygon_address_balances_by_token` | same as arbitrum | `POLYGON_FLIPSIDE.ez_token_transfers` + `ez_native_transfers` | **FLIPSIDE-DIRECT** |
| bsc | `fact_bsc_address_balances_by_token` | same as arbitrum | `BSC_FLIPSIDE.ez_token_transfers` + `ez_native_transfers` | **FLIPSIDE-DIRECT** |
| mantle | `fact_mantle_address_balances_by_token` | `address_balances("mantle")` → `address_credits_dune` | Dune-sourced `fact_mantle_token_transfers` | **VENDOR-DIRECT** (Dune) |
| solana | `fact_solana_address_balances_by_token` | direct select | `SOLANA_FLIPSIDE.fact_token_balances` + `fact_solana_native_token_balances` + Flipside staking | **VENDOR-DIRECT** (Flipside non-EZ) |
| ripple | `fact_ripple_address_balances` | direct select | `SONARX_XRP_BALANCES.token_balances` | **VENDOR-DIRECT** (SONARX) |
| aptos | `fact_aptos_address_balances` | `evm_address_balances("aptos")` → `fact_aptos_address_credits` (pass-through wrapper) | `APTOS_FLIPSIDE.fact_transfers` consumed without in-repo `token_transfer_events` transformation | **VENDOR-DIRECT** (thin Flipside wrapper) |
| ton | `fact_ton_address_balances_by_token` | `address_balances("ton")` → `fact_ton_address_credit_by_token` | `fact_ton_token_transfers` (in-repo aggregation; SONARX upstream below the wrapper) | **VISIBLE** |
| base | `fact_base_address_balances` | `evm_address_balances("base")` → `evm_address_credits("base")` | `fact_base_token_transfers` → `token_transfer_events("base")` → `fact_base_decoded_events` | **VISIBLE** |
| avalanche | `fact_avalanche_address_balances` | inline `evm_address_balances` shape | `fact_avalanche_address_credits` → `fact_avalanche_token_transfers` → `fact_avalanche_decoded_events` | **VISIBLE** |
| sonic | `fact_sonic_address_balances` | `evm_address_balances("sonic")` | same VISIBLE pattern (credits/debits → token_transfers → decoded_events) | **VISIBLE** |
| tron | `fact_tron_address_balances` | `evm_address_balances("tron")` | same VISIBLE pattern | **VISIBLE** |
| near | `fact_near_address_balances` | `evm_address_balances("near")` | same VISIBLE pattern | **VISIBLE** |
| hyperevm | `fact_hyperevm_address_balances` | `evm_address_balances("hyperevm")` | same VISIBLE pattern | **VISIBLE** |
| katana | `fact_katana_address_balances` | `evm_address_balances("katana")` | same VISIBLE pattern | **VISIBLE** |
| linea | `fact_linea_address_balances` | `evm_address_balances("linea")` | same VISIBLE pattern | **VISIBLE** |
| plasma | `fact_plasma_address_balances` | `evm_address_balances("plasma")` | same VISIBLE pattern | **VISIBLE** |
| monad | `fact_monad_address_balances` | `evm_address_balances("monad")` | same VISIBLE pattern | **VISIBLE** |
| tempo | `fact_tempo_address_balances` | `evm_address_balances("tempo")` | same VISIBLE pattern | **VISIBLE** |
| celo | `fact_celo_address_balances` | `evm_address_balances("celo")` | same VISIBLE pattern | **VISIBLE** |
| kaia | `fact_kaia_address_balances` | `evm_address_balances("kaia")` | same VISIBLE pattern | **VISIBLE** |
| sei | `fact_sei_address_balances` | `evm_address_balances("sei")` | credits/debits → `fact_sei_token_transfers` → `fact_sei_evm_token_transfers` → `fact_sei_decoded_events` (Dune-sourced raw events, in-repo decoding) | **VISIBLE** |
| stellar | `fact_stellar_address_balances` | `evm_address_balances("stellar")` | credits/debits → `fact_stellar_token_transfers` (SONARX BigQuery upstream below the wrapper) | **VISIBLE** |
| provenance | `fact_provenance_address_balances` | `evm_address_balances("provenance")` | `fact_provenance_address_credits` parses Cosmos `coin_received` events from `GOLD_PROVENANCE.FACT_EVENTS` (in-repo Cosmos parsing) | **VISIBLE** |

### Balance-path bucket sizes

- **VISIBLE (17):** base, avalanche, sonic, tron, near, hyperevm, katana, linea, plasma, monad, tempo, celo, kaia, sei, stellar, provenance, ton
- **FLIPSIDE-DIRECT (5):** ethereum, arbitrum, optimism, polygon, bsc
- **VENDOR-DIRECT (4):** mantle (Dune), solana (Flipside non-EZ), ripple (SONARX), aptos (Flipside pass-through)

## Per-chain classification — transfer path

`stablecoin_metrics_all` reads `fact_<chain>_stablecoin_transfers` uniformly (`macros/stablecoins/stablecoin_metrics_all.sql:15`). That model is materialized by the `agg_chain_stablecoin_transfers` macro (`macros/stablecoins/agg_chain_stablecoin_transfers.sql`), whose per-chain Jinja branches diverge. `{% elif %}` is sequential — the first matching branch wins.

| Chain | Branch | Transfer source | Premint dim filter | Bridge dim filter | Classification |
|---|---|---|---|---|---|
| ethereum | else (line 357) | `ETHEREUM_FLIPSIDE.ez_decoded_event_logs` | yes | yes | FLIPSIDE-DIRECT source + VISIBLE classification |
| avalanche | else | `AVALANCHE_FLIPSIDE.ez_decoded_event_logs` | no | no | FLIPSIDE-DIRECT |
| base | else | `BASE_FLIPSIDE.ez_decoded_event_logs` | no | no | FLIPSIDE-DIRECT |
| bsc | else | `BSC_FLIPSIDE.ez_decoded_event_logs` | no | no | FLIPSIDE-DIRECT |
| gnosis | else | `GNOSIS_FLIPSIDE_OSS.ez_decoded_event_logs` | no | no | FLIPSIDE-DIRECT |
| optimism | else | `OPTIMISM_FLIPSIDE.ez_decoded_event_logs` | no | no | FLIPSIDE-DIRECT |
| polygon | else | `POLYGON_FLIPSIDE.ez_decoded_event_logs` | no | no | FLIPSIDE-DIRECT |
| arbitrum | line 329 (premint-less EVM) | `fact_arbitrum_token_transfers` | no | no | VISIBLE |
| mantle | line 329 | `fact_mantle_token_transfers` (Dune-sourced) | no | no | VISIBLE wrapper, Dune upstream |
| sonic | line 329 | `fact_sonic_token_transfers` | no | no | VISIBLE |
| hyperevm | line 329 | `fact_hyperevm_token_transfers` | no | no | VISIBLE |
| linea | line 329 | `fact_linea_token_transfers` | no | no | VISIBLE |
| plasma | line 329 | `fact_plasma_token_transfers` | no | no | VISIBLE |
| monad | line 329 | `fact_monad_token_transfers` | no | no | VISIBLE |
| tempo | line 329 | `fact_tempo_token_transfers` | no | no | VISIBLE |
| celo | line 290 (premint-aware EVM) | `fact_celo_token_transfers` | yes | no | VISIBLE |
| kaia | line 290 | `fact_kaia_token_transfers` | yes | no | VISIBLE |
| aptos | line 290 | `fact_aptos_token_transfers` | yes | no | VISIBLE wrapper, Flipside upstream |
| sei | line 290 | `fact_sei_token_transfers` | yes | no | VISIBLE |
| katana | line 290 | `fact_katana_token_transfers` | yes | no | VISIBLE |
| near | line 290 | `fact_near_token_transfers` | yes | no | VISIBLE |
| tron | line 72 (custom) | `fact_tron_token_transfers` | yes | yes | VISIBLE |
| ton | line 124 (custom) | `fact_ton_token_transfers` | yes | no | VISIBLE |
| solana | line 165 (custom UNION) | `SOLANA_FLIPSIDE_DEFI.fact_token_mint_actions` + `fact_token_burn_actions` + `SOLANA_FLIPSIDE.fact_transfers` | yes | no | VENDOR-DIRECT source + VISIBLE classification |
| ripple | line 7 (custom) | `fact_ripple_token_transfers` | no | no | VISIBLE wrapper, SONARX upstream |
| stellar | line 40 (custom) | `fact_stellar_token_transfers` | no | no | VISIBLE wrapper, SONARX BigQuery upstream |
| provenance | none — no matching branch | n/a — falls to else clause whose Flipside source does not exist for provenance | n/a | n/a | **unclear** — see open follow-ups |

### Dead-code note

`agg_chain_stablecoin_transfers.sql:431` lists arbitrum inside the `{% else %}` source-clause. Arbitrum matches the line-329 branch first, so the line-431 arbitrum branch is unreachable.

## Combined classification (balance × transfer)

A chain's overall parity-debug visibility is the AND of its balance and transfer paths. Hybrid chains are partially explainable: one of {supply, transfer-volume} traces to in-repo logic and the other does not.

| Combined bucket | Count | Chains |
|---|---|---|
| **Fully VISIBLE** — both balance and transfer paths in-repo | 14 | tron, near, hyperevm, katana, linea, plasma, monad, tempo, sonic, celo, kaia, sei, stellar, ton |
| **VISIBLE balance, unclear transfer** | 1 | provenance |
| **HYBRID** — one path direct, the other visible | 7 | ethereum (DIRECT balance, hybrid transfer), arbitrum (DIRECT balance, VISIBLE transfer), mantle (DIRECT balance, VISIBLE-wrapper transfer), avalanche (VISIBLE balance, DIRECT transfer), base (VISIBLE balance, DIRECT transfer), aptos (DIRECT balance, VISIBLE-wrapper transfer), ripple (DIRECT balance, VISIBLE-wrapper transfer) |
| **Fully DIRECT** — both paths terminate in vendor pre-aggregations | 4 | optimism, polygon, bsc, solana |

## Implications

For the **14 fully VISIBLE chains**, parity divergence against nextgen reduces to a specific macro decision: a premint filter, a bridge classification, a decoded-event extraction rule. Standard parity-debug path applies.

For the **7 HYBRID chains**, only one metric class is explainable:
- ethereum, arbitrum, mantle, aptos, ripple — supply divergence is vendor-opaque; transfer-volume divergence is explainable (or vice versa for avalanche/base).
- ethereum-specific: the Flipside balance source is layered with two in-repo overlays (MakerDAO VAT for DAI, genesis ETH for native). Those overlays are explainable; the underlying daily balance state is not.

For the **4 fully DIRECT chains** (optimism, polygon, bsc, solana), parity divergence is unexplainable from this repo. The available resolution paths are:
1. **Accept and bound** — quantify the divergence, set a tolerance band, communicate "vendor-opaque, accepted delta ≤ X%".
2. **Vendor documentation** — request Flipside's `ez_balances_erc20_daily` and `ez_token_transfers` semantics (mint/burn classification, zero-balance handling, rebase support, wrapped-token treatment) and validate that nextgen matches by definition.
3. **In-repo re-implementation** — rewrite LEGACY for these chains to compute balance from decoded events (the `evm_address_balances` pattern). Eliminates the gap but is a substantial migration of LEGACY itself.

## Path to resolve

This is a methodology / source-traceability gap rather than a missing cube. There is no single PR that closes it; each bucket has its own resolution shape.

### For fully DIRECT chains (4): empirical bound + vendor docs

Per-chain decision required from the metrics-semantic owner: which of the three resolution paths above applies. For each chain, surface the chosen path on the chain's definition-page Status section so QH consumers can see the parity confidence tier.

### For HYBRID chains (7): annotate per-metric

Each HYBRID chain has one metric class that is parity-debuggable and one that is not. The chain-level definition pages should call this out per-metric (e.g. "ethereum supply: parity vs LEGACY reflects Flipside `ez_balances_erc20_daily`; ethereum transfer volume: parity reflects in-repo decoded-event aggregation").

### For fully VISIBLE chains (14): standard parity-debug applies

No additional work required for the gap itself. These chains follow the normal parity-debug pattern documented in `../legacy_methodology/`.

### Schema-level enrichment (optional)

A `meta.legacy_source_visibility` tag on each `fact_<chain>_address_balances*` and `fact_<chain>_stablecoin_transfers` schema.yml entry (`visible` | `flipside_direct` | `vendor_direct:<vendor>`) would surface this classification in `dbt-docs` and any Huntress / catalog tooling that reads schema metadata. Useful for consumer self-service; not strictly required to close the methodology gap.

## Tracking

Tracking-only. No active implementation issue — the gap is informational and unblocks the parity confidence-tier conversation rather than directing a single fix.

Related open legacy bug fixes (not this gap, but adjacent):
- `Artemis-xyz/dbt#4567` (arbitrum premint coverage), `#4568` (avalanche + polygon umbrella widening), `#4569` (sei premint coverage) — per `legacy_bug_fixes_open.md`.

## Cross-refs

- Companion analyst working trace (paired artifact): `joanna/planning/2026-05-20-legacy-stablecoin-chain-source-audit.md` — exhaustive per-chain file:line citations, dispatch context, methodology notes. Not in this repo.
- Adjacent legacy correctness work: [`legacy_bug_fixes_open.md`](legacy_bug_fixes_open.md).
- Legacy methodology archaeology: [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md), [`../legacy_methodology/supply_zeroing.md`](../legacy_methodology/supply_zeroing.md).
- Affected metric definition: [`../definitions/supply.md`](../definitions/supply.md) (parity confidence varies by chain per the classification above).
- Canonical macro entry points:
  - `macros/stablecoins/stablecoin_balances.sql` — per-chain balance source routing.
  - `macros/stablecoins/stablecoin_metrics_all.sql` — uniform transfer source ref.
  - `macros/stablecoins/agg_chain_stablecoin_transfers.sql` — per-chain transfer aggregation branches.
  - `macros/address_balances/address_balances_by_token.sql` — `address_balances` and `address_balances_with_flipside_ez` macros.
  - `macros/address_balances/evm_address_balances.sql` — `evm_address_balances` macro.
  - `macros/address_balances/evm_address_credits.sql` — `evm_address_credits` macro (to in-repo `fact_<chain>_token_transfers`).
  - `macros/address_balances/address_credits.sql` — `address_credits` macro (to Flipside EZ).

## Open follow-ups

1. **provenance transfer path** — provenance does not appear in any branch of `agg_chain_stablecoin_transfers`. Either the chain has a balance-only LEGACY pipeline or `fact_provenance_stablecoin_transfers` silently produces zero rows. Verify materialization status.
2. **gnosis** — referenced in `agg_chain_stablecoin_transfers.sql:442` for transfers but has no `fact_gnosis_address_balances*` model. Likely transfer-only LEGACY chain or fully deprecated.
3. **Dead-code cleanup** — `agg_chain_stablecoin_transfers.sql:431` arbitrum source clause is unreachable (line-329 elif matches first). Eligible for a follow-up cleanup PR.
4. **`_by_token` vs non-`_by_token` split** — the bifurcation in `stablecoin_balances.sql:25-34` is undocumented. Origin would help future readers reason about why some chains use credit/debit-by-token and others use plain credit/debit.
