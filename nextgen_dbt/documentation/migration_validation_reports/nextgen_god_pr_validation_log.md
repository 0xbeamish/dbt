# NextGen God PR — Validation Log

**PR:** #3079 (`akhil/nextgen-god-branch`)
**Started:** 2026-02-18

Flagged items from chain-by-chain validation. Each entry points to the relevant validation report for full context.

---

## Global Issues

| Sev | Issue | Affected | Status |
|-----|-------|----------|--------|
| P0 | `fact_evm_events.sql` selects stale `has_override`/`override_event_type`/`override_decoded_log` instead of `additional_chain_metadata` | All chains (unified layer) | Mitigated — unified models disabled |
| ~~P0~~ P2 | Arbitrum `l1_fee` NULL — resolved. Nitro embeds L1 cost in `tx_fee`; no separate `l1_fee` exists upstream. **Web-verified**: Arbitrum receipts have `gasUsedForL1` but no `l1_fee` ([Arbitrum RPC docs](https://docs.arbitrum.io/build-decentralized-apps/arbitrum-vs-ethereum/rpc-methods)); OP Stack receipts have separate `l1Fee` ([Chainstack docs](https://docs.chainstack.com/reference/optimism-gettransactionreceipt)). | Arbitrum | Resolved |
| ~~P2 (Decision)~~ | **L1 chains packing `l1_settlement_data` with all-NULL fields.** **Resolved.** Convention established: if the key exists in the upstream parquet, pack it into `additional_chain_metadata` regardless of value. Snowflake LATERAL FLATTEN confirmed all Goldsky L1 chains (Berachain, Plasma, HyperEVM, Tempo, Story) have L1 fee keys in parquet (always empty strings). All now consistently pack `l1_settlement_data` + `blobs`. Only omit keys that are hardcoded nulls for fields NOT in the source (e.g., Celo `gateway_fee_recipient`). Story updated to match. Linea (ZK rollup, same empty keys) also updated. | All Goldsky chains | Resolved |
| P2 (Decision) | **Audit hash fields for unnecessary NULL padding.** Some chains include always-NULL fields in `source_row_hash` computation (e.g., L1 fee fields that are always empty for L1 chains, phantom columns). These contribute empty-string coalesces that add no change-detection value and may mask real changes behind hash collisions. **Need global audit:** verify every field in every chain's hash is actually mutable/non-null for that chain. | All chains | Open |

## Linea

**Report:** [`linea_migration_validation_report.md`](linea_migration_validation_report.md)
**Status:** PASS (validation) · DISABLED (models `enabled: false` — warehouses pending)

| Sev | Issue |
|-----|-------|
| ~~P1~~ | ~~**All models disabled — legacy receipt pipeline.**~~ **RESOLVED.** Receipt data now inline in transactions parquet. Fixed `parquet_raw:hash` → `parquet_raw:transaction_hash`. Added 5 receipt field extractions at RAW. Bronze computes tx_fee, tx_succeeded, gas_used, effective_gas_price, cumulative_gas_used, receipt_contract_address. Silver transactions deprecated. Gold reads from Bronze. Receipts models (raw + bronze) deprecated. Pipeline matches standard Goldsky pattern (Ink reference). Models remain `enabled: false` pending warehouse creation. |
| P2 (Info) | L1 fee NULL — architecturally correct. Linea (ZK rollup) embeds L1 costs in gas price; no separate `l1_fee` receipt field exists. **Web-verified** against [Linea gas docs](https://docs.linea.build/developers/guides/gas/gas-on-linea). Same pattern as Arbitrum Nitro. |
| P2 (Info) | **`l1_settlement_data` + `blobs` domains added.** Snowflake LATERAL FLATTEN confirmed Linea parquet has 5 L1 fee keys + `max_fee_per_blob_gas` (all empty strings). Per convention (pack if key exists upstream), added domains to Bronze. |
| P2 (Doc) | Bronze blocks schema.yml `additional_chain_metadata` says "NULL" but model packs `consensus` domain (difficulty, sha3_uncles). Cosmetic. |

## Arbitrum

**Report:** [`arbitrum_migration_validation_report.md`](arbitrum_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| P1 | **Metrics fee decomposition gap (3 components).** Legacy `ez_arbitrum_metrics` fee section depends on specialty sources not in nextgen medallion: **(1) Timeboost auction fees** — decoded `AuctionResolved` events at `0x5fcb...`; nextgen has `timeboosted` boolean per-tx but not auction amounts. **(2) L1 data cost** — Ethereum L1 observation of batch poster contracts `0x1c47...`/`0x4c6f...`; nextgen has `gas_used_for_l1` per-tx (±30% vs legacy daily). **(3) USD prices** — expected gap, metrics layer concern. Without (1) and (2): `fees_native`, `treasury_fee_allocation`, `l1_fee_allocation` cannot be reproduced. Core pipeline correct; metrics layer must solve. |
| P2 (Info) | **No true data gaps.** All 50+ staging + 22 projects legacy models traced to ultimate sources — all are derivations of data already in Gold (events, traces, transactions). No early stitching needed. Bottleneck for metrics parity is decoded events layer, not core pipeline. |

## Optimism

**Report:** [`optimism_migration_validation_report.md`](optimism_migration_validation_report.md)
**Status:** PASS (re-validated 2026-03-04)

| Sev | Issue |
|-----|-------|
| P2 (Doc) | **Bronze blocks schema.yml has 11 phantom columns.** `network`, `mix_hash`, `blob_gas_used`, `excess_blob_gas`, `difficulty`, `sha3_uncles`, `uncle_blocks`, `parent_beacon_block_root`, `withdrawals`, `withdrawals_root`, `total_difficulty` listed as top-level but packed into `additional_chain_metadata` VARIANT. SQL outputs 27 columns; schema.yml documents 38. |
| P2 (Doc) | **Bronze + Gold blocks `additional_chain_metadata` description says "NULL".** Model packs `blobs` + `consensus` domains but descriptions say "NULL for Optimism - no chain-specific block fields". |
| P2 (Info) | **Transactions hash field count inconsistency vs Base.** Optimism hash has 18 fields; Base has 23. Optimism omits `l1_fee_scalar`, `l1_base_fee_scalar`, `l1_blob_base_fee`, `l1_blob_base_fee_scalar`, `mint`, `source_hash`. Part of global hash audit (tracked in Global Issues). |
| P2 (Info) | **No true data gaps.** All ~55 legacy models traced — all derivations. Genesis stablecoin transfers already stitched in Silver. Bottleneck for metrics parity is decoded events layer. |
| P2 (Info) | Legacy `fact_optimism_l1_data_cost.sql` **superseded** — nextgen has per-tx `l1_fee` natively from OP Stack receipts. |
| ~~P2 (Doc)~~ | Gold transactions comment says "NULL for L1 chains" — should note also NULL for Arbitrum Nitro/Linea ZK L2s. **Fixed.** |
| ~~P2 (Doc)~~ | 4 stale `override_decoded_log` references in RAW/Bronze schema.yml. **Fixed.** |
| ~~P2 (Doc)~~ | Bronze `additional_chain_metadata` schema.yml used flat `l1.` prefix instead of domain structure. **Fixed.** |

## Berachain

**Report:** [`berachain_migration_validation_report.md`](berachain_migration_validation_report.md)
**Status:** PASS — `enabled: true` (PR #3215, merged); final re-validation 2026-03-05 on latest main (post #3259)

| Sev | Issue |
|-----|-------|
| P2 (Info) | **No true data gaps.** All 5 legacy specialty models (decoded events, token transfers, DEX volumes, metrics, supply) are derivations of data already in Gold. No tack-in files, no genesis data. |
| ~~P2 (Doc)~~ | ~~Bronze transactions schema.yml missing `additional_chain_metadata` column documentation.~~ **Fixed.** |
| ~~P2 (Doc)~~ | ~~Gold transactions column 21 listed `l1_fee` in report.~~ `gold_schema.sql` outputs `additional_chain_metadata` (VARIANT). **Fixed** (2026-03-04). |
| ~~P2 (Info)~~ | ~~**Goldsky L1 `l1_settlement_data` inconsistency.**~~ Resolved. Convention established: pack if key exists in parquet. All Goldsky L1 chains now consistent. |

## Avalanche

**Report:** [`avalanche_migration_validation_report.md`](avalanche_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| P2 (Doc) | **RAW blocks schema.yml drift.** 6 columns in SQL not documented (`total_difficulty`, C-Chain fields, `updated_at`). 3 phantom columns in schema.yml not in SQL (`withdrawals`, `withdrawals_root`, `requests_hash`). |
| P2 (Info) | **No true data gaps.** All ~44 legacy models traced — all derivations of data already in Gold. No genesis tack-ins. Bottleneck for metrics parity is decoded events layer. |

## Abstract

**Report:** [`abstract_migration_validation_report.md`](abstract_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| P1 | **Metrics gap.** Legacy `ez_abstract_metrics` depends on decoded events and fundamental metrics not in nextgen. Core pipeline correct; metrics layer must solve. |
| P2 (Info) | **No traces.** Goldsky does not provide traces parquet for Abstract. `fact_types` correctly excludes traces. |
| P2 (Info) | **ZKsync L1 fees available.** Unlike Linea (ZK rollup, no L1 fee fields), Abstract (ZK Stack) has `receipt_l1_fee` etc. from Goldsky — correctly packed into `l1_settlement_data` domain. |
| P2 (Info) | **`receipt_root_hash` phantom removed.** Snowflake LATERAL FLATTEN confirmed `receipt_root_hash` does NOT exist in Abstract parquet (verified 2026-02). Was extracted at RAW and packed into `receipt_metadata` domain at Bronze. Removed from both RAW extraction and Bronze packing per convention (only pack keys that exist upstream). **Fixed.** |

## BSC (BNB Smart Chain)

**Report:** [`bsc_migration_validation_report.md`](bsc_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| P1 | **Metrics gap.** Legacy `ez_bsc_metrics` + 5 other metric models depend on decoded events and specialty models not in nextgen. Core pipeline correct; metrics layer must solve. |
| P2 (Info) | **Heavy specialty model set.** ~35 staging + ~12 project legacy models — one of the largest. All derivations of Gold data. No early stitching needed. |
| P2 (Info) | **Blob fields mostly NULL.** BSC gained EIP-4844 via Haber fork (June 2024); blob fields are NULL for pre-Haber blocks. Correct behavior. |

## Codex

**Report:** [`codex_migration_validation_report.md`](codex_migration_validation_report.md)
**Status:** PASS (2 P1 schema.yml drift issues)

| Sev | Issue |
|-----|-------|
| P1 | **Gold transactions schema.yml documents `l1_fee` instead of `additional_chain_metadata`.** The `gold_columns('evm', 'transactions')` macro outputs `additional_chain_metadata` (VARIANT passthrough) since 2026-02-19, but the schema.yml still lists `l1_fee` (float). Affects all 22 chains globally, not Codex-specific. |
| P1 | **RAW traces schema.yml `trace_id` mismatch.** SQL model uses `trace_id` as unique_key (Goldsky backfilled it), but schema.yml says "REMOVED: trace_id is a phantom column" and tests `[transaction_hash, id]` composite key instead. Schema.yml not updated after trace_id backfill. |
| P2 (Info) | **No true data gaps.** All 8 legacy models traced — all derivations of Gold data. Specialty models (token_transfers, decoded_events, address_balances) depend on decoded events layer. |
| P2 (Info) | **Clean Ink reference match.** Codex is a 1:1 structural match with Ink (Goldsky OP Stack reference). Same RAW columns, same `additional_chain_metadata` domains (`l1_settlement_data` + `blobs`), same 24-column Gold schema, same Silver active/disabled pattern. |
| P2 (Info) | **No protocol contracts in seed.** Expected for new chain onboarding. |

## Gnosis

**Report:** [`gnosis_migration_validation_report.md`](gnosis_migration_validation_report.md)
**Status:** PASS (validation, 2 issues fixed) · DISABLED (models `+enabled: false`)

| Sev | Issue |
|-----|-------|
| ~~P0~~ | **Sources.yml commented out + wrong database.** `gnosis_sources.yml` was commented out and referenced `GNOSIS_FLIPSIDE_OSS` (doesn't exist). Actual database is `GNOSIS_FLIPSIDE` (15.7B rows across 4 tables). All 4 RAW models referenced wrong source. **FIXED** — uncommented sources.yml, corrected database, updated all 4 RAW models. |
| ~~P0~~ | **Gold transactions syntax error.** `gold_gnosis_transactions.sql` had duplicate `) }}` — would cause Jinja compilation error. **FIXED** — removed stray closing. |
| P2 (Info) | **Data source exists.** Despite `dbt_project.yml` comment "Flipside dropped Gnosis data source (rugpulled)", the `GNOSIS_FLIPSIDE` imported database is active with 8.0B traces, 7.2B events, 342.6M transactions, 45.0M blocks. The dropped source was the OSS variant (`GNOSIS_FLIPSIDE_OSS`). |
| P2 (Info) | **Heavy specialty model set.** 41 legacy models across 9 project areas. All derivations of Gold data. No early stitching needed. |
| P2 (Info) | **No true data gaps.** All legacy models traced. Bottleneck for metrics parity is decoded events layer, not core pipeline. |
| P2 (Info) | **Warehouse sizing correct.** All fact types <10B rows — SMALL/XL appropriate. Both warehouses exist. |
| P2 (Info) | **Dagster job/schedule missing.** Must be created before chain can be activated. |

## Ink

**Report:** [`ink_migration_validation_report.md`](ink_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| ~~P2 (Doc)~~ | **Silver schema.yml "INNER JOIN" → "LEFT JOIN".** 7 occurrences. **Fixed.** |
| P2 (Info) | **No true data gaps.** All 12 legacy models traced — all derivations. Bottleneck for metrics parity is decoded events layer. |
| P2 (Info) | **No protocol contracts in seed.** 5 addresses documented for future specialty model migration (Superchain bridge, Tydro lending, USDT0/OFT). |

## HyperEVM

**Report:** [`hyperevm_migration_validation_report.md`](hyperevm_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| ~~P1~~ | **Missing protocols in protocols_seed.csv.** `hyperevm` and `felix` protocol_codes were not in `protocols_seed.csv`. **Fixed.** |
| ~~P2 (Doc)~~ | **Gold transactions schema.yml massive drift.** Listed ~45 columns but SQL outputs 24. **Fixed** — synced to 24-column slim schema. |
| P2 (Info) | **No true data gaps.** All 25 legacy models traced — all derivations. Well-architected three-source UNION for events data quality (main 81M + backfill + missing 133K rows). |

## Ethereum

**Report:** [`ethereum_migration_validation_report.md`](ethereum_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| P2 (Doc) | **Bronze genesis schema.yml had ~16 phantom columns.** Trimmed to actual 26-column output. **Fixed.** |
| P2 (Doc) | **Silver transactions schema.yml had 6 phantom columns.** Removed blob/auth phantom columns, added `additional_chain_metadata` + `source_unique_id`. **Fixed.** |
| P2 (Info) | **No true data gaps.** All 57+ legacy models are derivations of data already in Gold. Genesis transactions (8,893 rows) handled via Silver UNION. Bottleneck for metrics parity is decoded events layer. |

## Kaia

**Report:** [`kaia_migration_validation_report.md`](kaia_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| P2 (Doc) | **Silver schema.yml has phantom columns for disabled models.** Silver blocks lists ~30+ columns (network, builder_name, blob_gas_used, etc.), Silver transactions lists blob/auth/signature phantom columns. All cosmetic since models are disabled. |
| P2 (Info) | **Kaia-unique `chain_specific_fees` domain.** Delegated fee mechanism: `fee_payer` + `priority_fee_per_gas` packed into `additional_chain_metadata` on transactions. Only Kaia uses this domain. |
| P2 (Info) | **No true data gaps.** All ~10+ legacy specialty models are derivations of data already in Gold. Legacy hardcoded constants (base fee, emission rates, foundation addresses) documented for future seed migration. |

## Plasma

**Report:** [`plasma_migration_validation_report.md`](plasma_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| ~~P1~~ | **Missing `syrup_finance` protocol in `protocols_seed.csv`.** Protocol code `syrup_finance` used for syrupUSDT contract in `protocol_contracts_seed.csv` but not defined in `protocols_seed.csv`. FK orphan. **Fixed.** |
| P2 (Info) | **Unique `ingestion_metadata` domain.** Plasma is the only chain packing Snowpipe metadata (`filename`, `load_timestamp_utc`) into `additional_chain_metadata` on transactions. Architectural choice, not a bug. |
| P2 (Info) | **No true data gaps.** All 23 legacy staging models are derivations of data already in Gold. No genesis, no pre-launch tack-in data. Bottleneck for metrics parity is decoded events layer. |

## Story

**Report:** [`story_migration_validation_report.md`](story_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| P2 (Doc) | **RAW events schema.yml phantom columns.** Lists `filename_snowpipe` and `load_timestamp_utc_snowpipe` but RAW SQL does not extract them. Cosmetic. |
| P2 (Info) | **No traces.** Only 3 fact types (blocks, events, transactions). No traces parquet from Goldsky. Legacy pipeline also has no traces. `fact_types` correctly reflects this. |
| ~~P2 (Info)~~ | ~~**Lean `blobs`-only domain.**~~ Snowflake LATERAL FLATTEN confirmed Story parquet has 5 L1 fee keys (always empty). Per convention (pack if key exists upstream), `l1_settlement_data` domain added to Bronze. Story now matches other Goldsky L1 chains. **Fixed.** |
| P2 (Info) | **No true data gaps.** All 5 staging + 1 projects legacy models are derivations. Supply model depends on `story_daily_supply_data` seed. Bottleneck for metrics parity is decoded events layer. |

## Celo

**Report:** [`celo_migration_validation_report.md`](celo_migration_validation_report.md)
**Status:** PASS (re-validated 2026-03-04, production duplicate rows fixed — PR #3240)

| Sev | Issue |
|-----|-------|
| ~~P0~~ | **9 compilation-blocking missing column references (Snowflake-verified). Fixed.** Added 4 real parquet fields to RAW. 5 phantom columns handled per cross-chain convention: `withdrawals_root`/`receipt_contract_address` omitted from Bronze, NULL-padded at Gold only; `error`→`error_reason` NULL in Bronze (matches Unichain/Linea); VARIANT domain NULLs for `gateway_fee_recipient`/`fee_currency` (L1). |
| ~~P1~~ | **Production full-refresh duplicate rows in `bronze_celo_l1_transactions`.** 2026-03-03 full-refresh: Bronze had 1.45B rows vs RAW 726M (2x). Transient Snowflake CTAS issue — RAW view QUALIFY dedup not applied. **Fixed** — added defensive QUALIFY dedup to Bronze. PR #3240. |
| P2 (Doc) | Silver traces schema.yml "INNER JOIN" → "LEFT JOIN". `da_layer` `ethereum` → `eigenda`. **Fixed.** |
| P2 (Doc) | Bronze blocks schema.yml says "NULL for Celo" but model packs `consensus` domain (difficulty, total_difficulty, sha3_uncles). Cosmetic. |
| P2 (Info) | **No `l1_settlement_data` domain.** Celo is OP Stack L2 but Goldsky doesn't provide L1 fee fields yet. Gold `additional_chain_metadata` VARIANT passes through with no L1 settlement data. |
| P2 (Info) | **5 phantom columns — check upstream Goldsky availability.** `withdrawals_root`, `receipt_contract_address`, `gateway_fee_recipient`, `fee_currency` (L1), `error` (traces) are not in current Celo parquet but exist in other Goldsky chains. We control ingestion and sometimes miss columns. |
| ~~P2 (Follow-up)~~ | **Unnecessary NULL keys inside `additional_chain_metadata` VARIANT.** `gateway_fee_recipient` and `'blobs', null::variant` removed from Bronze txns — these keys do NOT exist in Celo parquet (Snowflake LATERAL FLATTEN verified). Convention: only pack keys that exist upstream. **Fixed.** |

## Polygon

**Report:** [`polygon_migration_validation_report.md`](polygon_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| P2 (Info) | **No true data gaps.** All ~48 legacy models traced — all derivations. One of the largest legacy specialty sets (~25 project models: Aave V3, Uniswap V3, QuickSwap, Balancer V2, Chainlink, Lido/stMATIC). Bottleneck for metrics parity is decoded events layer, not core pipeline. |
| P2 (Info) | **Flipside L1 — all `additional_chain_metadata` NULL.** Correct. No blob fields, no L1 fees, no chain-specific data at any layer. Full parity with Ethereum reference (only justified differences: Ethereum has blob/Beacon/EIP-7702 fields). |
| P2 (Info) | **Silver fully deprecated.** All 4 models `enabled=false`. Correct for Flipside — provides tx addresses directly in RAW source. |

## Tempo

**Report:** [`tempo_migration_validation_report.md`](tempo_migration_validation_report.md)
**Status:** PASS (re-validated 2026-03-04, 7 stale doc items corrected, schema.yml descriptions fixed)

| Sev | Issue |
|-----|-------|
| ~~P2 (Doc)~~ | **Report blocks `additional_chain_metadata` mismatch.** Previous report said NULL but Bronze packs `consensus` domain (4 fields). **Fixed** (2026-03-04). |
| ~~P2 (Doc)~~ | **Report Gold transactions column 21 stale.** Listed `l1_fee` but `gold_schema.sql` outputs `additional_chain_metadata`. **Fixed** (2026-03-04). |
| ~~P2 (Doc)~~ | **Report Gold blocks column count stale.** Said 41 columns, post-refactor = 26 columns. **Fixed** (2026-03-04). |
| ~~P2 (Doc)~~ | **Report Phase 1 legacy assessment incomplete.** `tempo_andantino` testnet has 12 legacy models (all derivations). **Fixed** (2026-03-04). |
| ~~P2 (Doc)~~ | **Bronze + Gold schema.yml blocks `additional_chain_metadata` description stale.** Said NULL but model packs `consensus` domain. **Fixed** (2026-03-04). |
| ~~P2 (Doc)~~ | **RAW transactions comment mislabeling.** Said "Tempo is an L2" -- it's L1. **Fixed.** |
| ~~P2 (Doc)~~ | **Silver schema.yml comment inconsistency.** Said "inner join filtering" but SQL uses LEFT JOIN. **Fixed.** |
| ~~P2 (Doc)~~ | **Bronze tip20_transfers schema.yml drift.** Only 1 of 16 columns documented. **Fixed.** |
| ~~P2 (Doc)~~ | **Old report referenced "Hypercore VM".** Tempo is EVM (Reth-based L1). **Fixed.** |
| P2 (Info) | **No traces.** Goldsky does not provide traces parquet for Tempo. `fact_types` correctly lists 3 types only. |
| P2 (Info) | **TIP-20 decoded data correctly migrated.** `additional_chain_metadata:decoded_event_data` domain via COALESCE in Silver. |
| P2 (Info) | **Legacy `tempo_andantino` models are all derivations.** No true data gaps. Bottleneck is decoded events layer. |
| ~~P2 (Info)~~ | ~~**Unnecessary `l1_settlement_data` domain packing.**~~ Resolved. Parquet has L1 fee keys (verified via LATERAL FLATTEN). Packing is correct per convention. |

## Sei

**Report:** [`sei_migration_validation_report.md`](sei_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| ~~P2 (Doc)~~ | **RAW blocks schema.yml massive drift.** ~14 phantom + ~13 undocumented columns. **Fixed** — synced to actual 25-column SQL output. |
| ~~P2 (Doc)~~ | **RAW traces schema.yml naming drift.** Used Bronze names instead of Dune RAW names. **Fixed** — synced to actual 37-column SQL output. |
| P2 (Doc) | **Silver schema.yml phantom columns.** Silver transactions lists ~11 phantom columns (blob/signature fields). Silver events lists old column names. All cosmetic since Silver disabled. |
| ~~P2 (Info)~~ | **VALUE overflow moved from RAW to Bronze.** `CASE WHEN VALUE > 1e38 THEN NULL` moved to Bronze. RAW now uses `VALUE::float` (pure type casting). **Fixed.** |
| P2 (Info) | **No true data gaps.** All ~47 staging + ~7 project legacy models are derivations. 7 Cosmos/IBC models out of scope (non-EVM). Bottleneck for metrics parity is decoded events layer. Dune `logs_decoded` table available for future use. |
| P2 (Info) | **Sei-specific `chain_specific_fees` domain.** Only `priority_fee_per_gas` packed (simpler than Kaia which also has `fee_payer`). |

## Monad

**Report:** [`monad_migration_validation_report.md`](monad_migration_validation_report.md)
**Status:** PASS (all P0/P1 issues found and fixed)

| Sev | Issue |
|-----|-------|
| ~~P1~~ | **Missing `monad` protocol in protocols_seed.csv.** FK orphan for AZND and USDT0 contracts. **Fixed** — added `monad` entry. |
| ~~P1~~ | **L2 mislabeling.** Bronze model and schema.yml described Monad as L2. Chain seed correctly says `layer-1`. Snowflake-verified: all L1 fee fields NULL. **Fixed** — all comments/descriptions corrected to L1; `l1_settlement_data` domain removed from `additional_chain_metadata` (kept `chain_specific_fees` + `eip7702_delegation_data`). |
| ~~P1~~ | **Missing blocks model.** Dune `zksync_dune.monad.blocks` has 56M rows (27 columns incl. blob fields). **Fixed** — RAW→Bronze→Gold blocks pipeline created with EIP-4844 blob fields; `fact_types` updated to include blocks. |
| ~~P2~~ | **2 missing stablecoin contracts** (LVUSD, suUSD). **Fixed** — added to protocol_contracts_seed. |
| P2 (Info) | **No true data gaps.** All 19 legacy models traced — all derivations. Bottleneck for metrics parity is decoded events layer, not core pipeline. `LOGS_DECODED` table available in Dune source for future use. |

## Tron

**Report:** [`tron_migration_validation_report.md`](tron_migration_validation_report.md)
**Status:** PASS (re-validated 2026-03-06; address audit + atomic units fix applied; deployment ready)

| Sev | Issue |
|-----|-------|
| ~~P1~~ | **RAW `source_value` type mismatch.** Changed to `::float` to match upstream SonarX type. **Fixed.** |
| ~~P1~~ | **~25 transaction + ~5 token_transfer source columns dropped at Bronze.** All packed into `additional_chain_metadata`: 7 transaction domains (`tron_transaction_data`, `tron_receipt`, `tron_addresses`, `tron_execution`, `tron_staking`, `tron_assets`, `tron_reference`) + `tron_transfer_metadata` for token transfers. **Fixed.** |
| ~~P1~~ | **TRC10/Internal numeric TokenId leaking into `contract_address`.** SonarX `evm_token_address` contains numeric TokenIds (not hex) for TRC10 (1.13B rows) and Internal (11.9M rows). Old coalesce produced junk contract addresses. Fixed with hex-only filter: `case when evm_token_address like '0x%'`. TRC10 → NULL (correct, no EVM contract), Internal → falls through to valid `evm_contract_address`. Native IDs preserved in `decoded_log.trx_token_address`. **Fixed.** |
| ~~P1~~ | **`decoded_log.value` using human-readable units.** Was `rt.value` (divided by decimals), should be `rt.source_value` (atomic units) per Tempo/Optimism convention. Human-readable kept as `value_human`. Dead-end `amount_raw`/`amount` top-level Bronze columns removed from Tron+Tempo. **Fixed.** |
| ~~P2~~ | **`raw_data_hex` in transactions `source_row_hash`.** Removed from hash. **Fixed.** |
| ~~P2~~ | **`block_burn` float truncation.** Added `round()` before cast. **Fixed.** |
| ~~P2~~ | **`transactions_count::number(9,0)` in RAW blocks.** Changed to `number(38,0)`. **Fixed.** |
| P2 | **Unified fee layer `is_gas_fee` incompatibility.** `fact_evm_transactions` uses gas-based check — FALSE for all Tron txns. TODO comment added to `fact_evm_transactions.sql`. Must fix before enabling Tron in unified layer. Out of scope for this PR. |
| ~~P2~~ | **TRC20 topic NULL sender/recipient.** Added coalesce to zero-address for mint/burn. **Fixed.** |
| ~~P2~~ | **Redundant `lower()` in Silver events.** Removed. **Fixed.** |
| ~~P2~~ | **`receipt_contract_address` NULL-padded for all txns.** Now correctly populated for `CreateSmartContract` transactions (evm_contract_address = deployed contract). Validated via Tron protocol research. **Fixed.** |
| P2 (Info) | **First SonarX provider chain.** SONARX_TRON.TRON_SHARE is an imported Sonarverse data share — not Flipside/Dune/Goldsky. Three source tables: BLOCKS (16 cols), TRANSACTIONS (56 cols), TOKEN_TRANSFERS (24 cols). All columns verified via INFORMATION_SCHEMA. |
| P2 (Info) | **No base events table.** SonarX provides no events/logs table. Token transfers ARE the events — `bronze_tron_token_transfers` flows through `silver_tron_events` (Tempo TIP-20 pattern) to `gold_tron_events`. |
| P2 (Info) | **No traces.** SonarX does not provide traces for Tron. `fact_types` correctly lists only `['blocks', 'events', 'transactions']`. |
| P2 (Info) | **No true data gaps.** All 28 legacy models traced — all derivations of transaction/token transfer data already in Gold. 1 hardcoded USDT genesis transfer (block 8418439) is token analytics concern, not core pipeline. |
| P2 (Info) | **5 stablecoin contracts + WLFI protocol added.** USDC, USDT, TUSD, USDD, USD1 in protocol_contracts_seed. WLFI (World Liberty Financial) added to protocols_seed. |
| P2 (Info) | **Metadata bucketing validated via Tron protocol research.** All NULL-padded Gold columns confirmed correct: `contract_type` ≠ EVM `tx_type` (operation classification vs encoding format), Energy ≠ gas (different economic model), `fee_limit` ≠ `gas_limit` (denominated in sun, not gas units), `nonce` NULL (Tron uses TAPOS replay protection via ref_block_bytes/hash). |

## Soneium

**Report:** [`soneium_migration_validation_report.md`](soneium_migration_validation_report.md)
**Status:** PASS (re-validated 2026-03-04 — blocks added)

| Sev | Issue |
|-----|-------|
| ~~P2~~ | **Blocks now available.** Goldsky `RAW_SONEIUM_BLOCKS_PARQUET` powered on. RAW→Bronze→Gold blocks pipeline created (20 parquet columns → 26-column Gold schema). `fact_types` updated to `['blocks', 'events', 'transactions']`. **Fixed.** |
| P2 (Info) | **No true data gaps.** All 10 legacy models traced — all derivations of Gold events/transactions or cross-chain Ethereum L1 observations (bridge). No genesis, no pre-provider data. Bottleneck for metrics parity is decoded events layer. |
| P2 (Info) | **No traces.** Goldsky does not provide traces parquet for Soneium. |
| P2 (Info) | **Clean Ink reference match.** Soneium is a 1:1 structural match with Ink (Goldsky OP Stack reference). Same RAW columns, same `additional_chain_metadata` domains (blocks: `consensus`; transactions: `l1_settlement_data` + `blobs`), same Gold schemas (26-col blocks, 24-col transactions). |

## Worldchain

**Report:** [`worldchain_migration_validation_report.md`](worldchain_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| P2 (Info) | **No true data gaps.** All 11 legacy models traced — all derivations. Bottleneck for metrics parity is decoded events layer, not core pipeline. |
| P2 (Info) | **No protocol contracts in seed.** Expected for initial migration. Key addresses documented: Superchain bridge `0x4704...`, L1 batch posters `0xff00...0480` and `0x069c...`. |
| P2 (Info) | **Clean Ink reference match.** Worldchain is a 1:1 structural match with Ink (Goldsky OP Stack reference). Same RAW columns, same `additional_chain_metadata` domains (`l1_settlement_data` + `blobs`), same 24-column Gold schema, same Silver active/disabled pattern. |

## Unichain

**Report:** [`unichain_migration_validation_report.md`](unichain_migration_validation_report.md)
**Status:** PASS (re-validated 2026-03-03, doc P2s fixed, warehouses upsized MEDIUM/2XL 2026-03-04)

| Sev | Issue |
|-----|-------|
| ~~P2 (Doc)~~ | ~~**9 stale override column references in schema.yml.**~~ **FIXED** (2026-03-03) — replaced with `additional_chain_metadata` documentation. |
| ~~P2 (Doc)~~ | ~~**`additional_chain_metadata` not documented in any schema.yml.**~~ **FIXED** (2026-03-03) — documented in all Bronze, Silver, and Gold schema.yml. |
| ~~P2 (Doc)~~ | ~~**RAW/Bronze transactions schema.yml phantom columns (~20 total).**~~ **FIXED** (2026-03-03) — removed 6 RAW + 15 Bronze phantom columns, added 3 missing real columns. |
| P2 (Info) | **Bronze blocks `additional_chain_metadata` omits `total_difficulty`.** Ink includes it; Unichain doesn't. Always empty/0 on OP Stack — cosmetic only. |
| P2 (Info) | **No true data gaps.** All 12 legacy models traced — all derivations of data already in Gold (events, transactions) or external sources (Dune, CoinGecko, Ethereum L1). No genesis, no pre-migration tack-ins. Bottleneck for metrics parity is decoded events layer. |
| P2 (Info) | **Clean Ink reference match.** Unichain is a 1:1 structural match with Ink (Goldsky OP Stack reference). Same RAW transaction columns, same `additional_chain_metadata` domains (`l1_settlement_data` + `blobs`), same 24-column Gold schema, same Silver active/disabled pattern. |

## Plume

**Report:** [`plume_migration_validation_report.md`](plume_migration_validation_report.md)
**Status:** PASS (re-validated 2026-02-20, post-refactor)

| Sev | Issue |
|-----|-------|
| P2 (Info) | **No true data gaps.** All 14 legacy models traced — all derivations. 3 core fact types migrated (blocks, events, transactions). No genesis, no pre-provider data. Bottleneck for metrics parity is decoded events layer. |
| P2 (Info) | **No traces.** Goldsky does not provide traces parquet for Plume. `fact_types` correctly excludes traces. |
| P2 (Info) | **Arbitrum Nitro `l1_fee` may be NULL.** Nitro embeds L1 cost in `tx_fee`; no separate `l1_fee` receipt field. `l1_settlement_data` domain packed per convention (key exists in parquet) but values may be empty. Same pattern as Arbitrum mainnet. |
| P2 (Info) | **Near-match to Ink reference.** Same Gold schemas (24-col txns via `gold_columns()`, 27-col events, 41-col blocks). Same Silver LEFT JOIN enrichment. Only `l1_settlement_data` domain differs: Plume has `l1_block_number` (Arbitrum), lacks `l1_blob_base_fee_scalar`/`l1_base_fee_scalar` (OP Stack). All differences provider-correct. |

## ZkSync

**Report:** [`zksync_migration_validation_report.md`](zksync_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| P2 (Info) | **No true data gaps.** All 13 legacy models (9 staging + 4 projects) traced -- all derivations of Gold transactions, Ethereum L1 observations (bridge contracts), Dune DEX volumes, CoinGecko prices, or manual supply seed. Bottleneck for metrics parity is decoded events layer, not core pipeline. |
| P2 (Info) | **New `zk_rollup` domain in `additional_chain_metadata`.** ZkSync-specific domain packing `l1_batch_number` and `l1_batch_tx_index` on both transactions and events. Not yet documented in PR_3079_REVIEW_ANALYSIS.md Section 2.1 domain table. |
| P2 (Info) | **No `l1_settlement_data` domain.** Correct -- Dune does not provide L1 fee receipt fields for ZkSync. Gold `l1_fee` will be NULL. ZkSync L1 costs are embedded in the gas mechanism, not exposed as separate receipt fields. |
| P2 (Info) | **`chain_specific_fees` domain on transactions.** Contains `priority_fee_per_gas` only (matches Sei pattern). Simpler than Kaia (which also has `fee_payer`). |
| P2 (Info) | **Silver fully deprecated.** All 4 models `enabled=false`. Correct for Dune -- provides tx addresses directly in RAW logs. |
| P2 (Info) | **No protocol contracts in seed.** Expected for initial chain migration. Key contract addresses for future: ZkSync Era Diamond Proxy `0x32400084C286CF3E17e7B677ea9583e60a000324`, L1 ERC20 Bridge `0x57891966931Eb4Bb6FB81430E6cE0A03AAbDe063`. |

## Base

**Report:** [`base_migration_validation_report.md`](base_migration_validation_report.md)
**Status:** PASS (re-validated 2026-03-03, all P1 issues resolved)

| Sev | Issue |
|-----|-------|
| ~~P1~~ | ~~**`additional_chain_metadata` domain naming mismatch on transactions.**~~ **RESOLVED.** Base now uses `l1_settlement_data` / `l1_to_l2_deposits_data`, matching all other chains. Cross-chain queries using `additional_chain_metadata:l1_settlement_data:l1_fee` now return correct values for Base. |
| ~~P2~~ | ~~**Blocks `additional_chain_metadata` domain split.**~~ **RESOLVED.** Base now uses 2-domain structure (blobs + consensus) matching Optimism. Beacon fields inside `consensus`. |
| P2 | **dbt_project.yml RAW materialization mismatch.** Project-level says `+materialized: view` for RAW but model SQL overrides to `incremental`. Model takes precedence; no functional impact. |
| P2 (Info) | **Warehouse sizing updated.** Traces (134.0B) → MEDIUM/3XL. Events (21.7B) → MEDIUM/2XL. Transactions (5.8B) and blocks (42.9M) remain SMALL/XL. |
| P2 (Info) | **No true data gaps.** All ~67 legacy models (48 staging + 19 projects) traced — all derivations. Legacy `fact_base_l1_data_cost` superseded by nextgen per-tx `l1_fee`. Bottleneck for metrics parity is decoded events layer, not core pipeline. |

## Sonic

**Report:** [`sonic_migration_validation_report.md`](sonic_migration_validation_report.md)
**Status:** PASS

| Sev | Issue |
|-----|-------|
| P2 (Doc) | **Gold transactions schema.yml `additional_chain_metadata` description inaccurate.** Says "NULL for Sonic (L1 chain, no chain-specific transaction fields)" but Bronze packs `chain_specific_fees.priority_fee_per_gas` into it. VARIANT flows through to Gold. Should say "VARIANT containing chain_specific_fees.priority_fee_per_gas". |
| P2 (Doc) | **Silver schema.yml phantom columns.** Silver blocks lists ~30+ columns (network, builder_name, blob_gas_used, etc.), Silver transactions lists blob/auth/signature phantom columns. All cosmetic since models are `enabled=false`. |
| P2 (Info) | **New chain -- no legacy data gaps.** Sonic is a new chain onboarding with no legacy `staging/` or `projects/` models. No data gap assessment needed. |
| P2 (Info) | **EIP-4844 blob fields.** Sonic blocks have `blob_gas_used`, `excess_blob_gas`, and `parent_beacon_block_root` from Dune source. Correctly packed into `additional_chain_metadata` (blobs + beacon domains). Kaia reference does not have these fields. |
| P2 (Info) | **Clean Kaia reference match.** Sonic is a near-1:1 structural match with Kaia (Dune L1 reference). Same RAW column patterns, same Silver deprecation, same `gold_columns()` usage. Only differences: Sonic has blob/beacon fields in blocks, Sonic lacks Kaia's `fee_payer` (delegated fee). Both have `chain_specific_fees.priority_fee_per_gas` in transactions. |
