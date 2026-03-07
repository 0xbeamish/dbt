# Chain Migration Validation Report: Tron

## Summary
- **Chain:** tron
- **Provider:** SonarX (SONARX_TRON.TRON_SHARE — imported data share from Sonarverse)
- **Migration Date:** 2026-02-23
- **Validation Date:** 2026-02-23
- **Re-validation (God PR Review):** 2026-02-24 (incorporates @0xbeamish PR review feedback)
- **Re-validation (post-fix):** 2026-02-25 (all P1 + P2 fixes applied; Tron protocol research validated metadata bucketing)
- **Re-validation (post-merge):** 2026-03-04 (merged latest main; resolved 3 additive conflicts in dbt_project.yml, evm_chains_config.sql, chains_seed.csv with Base/ZkSync/Sonic entries; all 8 phases re-verified PASS)
- **Re-validation (pre-deploy):** 2026-03-06 (fresh validation pass — all 8 phases PASS; warehouse sizing confirmed MEDIUM/XL blocks+events, MEDIUM/2XL transactions; Dagster job+schedule verified at ~/Projects/gokustats-back-end; deployment ready)
- **Re-validation (address audit):** 2026-03-06 (P1-3 TRC10/Internal numeric TokenId leak in contract_address — fixed with hex-only filter; P1-4 decoded_log.value atomic units fix; dead-end amount_raw/amount columns removed from Tron+Tempo Bronze)
- **Validator:** @chris (with Claude)
- **PR:** #3133
- **Status:** PASS — ready to merge and deploy (all P1/P2 issues resolved; P2-4 is_gas_fee is unified-layer scope, noted in fact_evm_transactions.sql)

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | PASS | 28 legacy files inventoried; 0 core tack-ins required |
| 2. Source Schema | PASS | All 3 SonarX source tables verified; RAW extracts all columns |
| 2.5. Medallion Architecture | FIXED | P1-1 resolved: `source_value` now `float` in RAW to match upstream |
| 3. Bronze Layer | FIXED | P1-2 resolved: 7 metadata domains for transactions, `tron_transfer_metadata` for token_transfers |
| 4. Silver Layer | PASS | Blocks/txns disabled; events ACTIVE (token transfers → events mapping + tx enrichment) |
| 5. Gold Layer | PASS | All 3 models use `gold_columns()` macro; correct warehouse config |
| 6. Schema.yml | PASS | All 4 tiers have schema.yml; column descriptions accurate |
| 7. Project Config | PASS | dbt_project.yml, evm_chains_config.sql both configured correctly |
| 8. Chain Seed | PASS | chain_id 728126428, TRX (6 decimals), layer-1, eip155 |
| 9. Protocol Contracts | PASS | 5 stablecoins (USDC, USDT, TUSD, USDD, USD1); WLFI protocol added |
| 10. Functional | PASS | All layers built; 35/35 pipeline tests pass; UNION ALL compatible |
| 11. Final Checklist | PASS | All dropped columns packed into metadata domains; receipt_contract_address populated |
| 12. GitHub Integration | PASS | PR #3133 open on `feature/migrate-tron-nextgen` |
| 13. Warehouse Sizing | PASS | MEDIUM/XL (blocks, events), MEDIUM/2XL (transactions); all 3 warehouses exist |
| 14. Deployment Readiness | PASS | Dagster job+schedule exist; `+group: tron` set; `_groups.yml` owner: Chris |

## Resolved Issues (from @0xbeamish PR review + re-validation)

### P1 — Fixed

**P1-1. RAW `source_value` type mismatch in `raw_tron_token_transfers.sql` — FIXED**

Changed `source_value::number(38,0)` to `source_value::float` to match upstream SonarX FLOAT type. RAW schema.yml updated accordingly.

**P1-2. ~25 transaction columns and ~5 token_transfer columns dropped at Bronze — FIXED**

All previously-dropped source columns are now packed into `additional_chain_metadata` VARIANT:

**Transactions** — 7 domains in `additional_chain_metadata`:
- `tron_transaction_data`: contract_type, info_result, info_result_message, fee_limit_trx, source_fee_limit, price_fee, usd_fee, usd_value, permission_id, type_url, block_hash
- `tron_receipt`: Full receipt VARIANT passthrough
- `tron_addresses`: trx_owner_address, trx_from_address, trx_to_address, trx_contract_address, trx_receiver_address, evm_contract_creator_address, trx_contract_creator_address, evm_account_address
- `tron_execution`: info_contract_result, ret, signature, scripts, parameter_value, raw_data_hex
- `tron_staking`: withdraw_amount, withdraw_expire_amount, unfreeze_amount, cancel_unfreezev2_amount, exchange_received_amount
- `tron_assets`: asset_name_hex, token_address, asset_issue_id
- `tron_reference`: expiration, ref_block_bytes, ref_block_hash, ref_block_num, transaction_timestamp, data

**Token Transfers** — `tron_transfer_metadata` domain added to `additional_chain_metadata`:
- block_hash, internal_transaction_index, transaction_info_result, trx_from_address, trx_to_address, trx_contract_address

**Additionally:** `receipt_contract_address` now correctly populated for `CreateSmartContract` transactions (was NULL-padded; Tron protocol research confirmed `evm_contract_address` IS the newly deployed contract address for creation txs).

**P1-3. TRC10/Internal numeric TokenId leaking into `contract_address` — FIXED**

SonarX provides dual-format addresses (EVM `0x` + TRX `T-prefix`) for all record types. However, for TRC10 and Internal transfers, `evm_token_address` contains a **numeric TokenId** (e.g., `1005074`), not a hex address — because TRC10 tokens are native protocol-level tokens with no EVM contract.

The original `coalesce(rt.evm_token_address, rt.evm_contract_address)` blindly picked the numeric ID for 1.14B rows (23% of all transfers), producing junk `contract_address` values that would fail all downstream joins expecting `0x` addresses.

**Snowflake validation (SONARX_TRON.TRON_SHARE.TOKEN_TRANSFERS):**

| Type | Rows | `evm_token_address` | `evm_contract_address` | Old coalesce result | Fixed result |
|------|------|---------------------|----------------------|---------------------|-------------|
| TRC20 (3.67B) | hex `0x...` | hex `0x...` | ✅ hex | ✅ hex (no change) |
| TRC721 (3.4M) | hex `0x...` | hex `0x...` | ✅ hex | ✅ hex (no change) |
| TRC10 (1.13B) | numeric ID | NULL | ⚠️ numeric ID | ✅ NULL (correct — no EVM contract) |
| Internal (11.9M) | numeric ID | hex `0x...` | ⚠️ numeric ID (shadowed hex) | ✅ hex (falls through) |

**Fix:** Added hex-only filter: `case when rt.evm_token_address like '0x%' then rt.evm_token_address end`. Applied to all three locations: top-level `contract_address`, `decoded_log.token_address`, and `source_row_hash`. The native TokenId is always preserved in `decoded_log.trx_token_address` (via `rt.token_address`).

**P1-4. `decoded_log.value` using human-readable units instead of atomic — FIXED**

`decoded_log.value` was using `rt.value` (human-readable, pre-divided by decimals by SonarX) instead of `rt.source_value` (atomic units / raw token denomination). The established convention across all chains is `value` = atomic units:
- Tempo TIP-20: `goldsky_hex_to_number` → atomic integer
- Optimism genesis: `balance_raw` → Wei (18 decimals)
- Downstream consumer `fact_evm_standardized_token_transfers` reads `decoded_log:"value"` expecting atomic units

**Fix:** Changed to `'value', rt.source_value`. Kept human-readable amount as `'value_human', rt.value` (free data from SonarX).

Also removed dead-end `amount_raw`/`amount` top-level Bronze columns from both Tron and Tempo token transfer models — these were a pointless rename round-trip (RAW value → Bronze amount → decoded_log value). Bronze is transient; only Gold is consumed, and the data flows via the VARIANT.

### P2 — Fixed or Tracked

**P2-1. `raw_data_hex` removed from `source_row_hash` — FIXED**

Immutable protobuf envelope added no change-detection value. Removed from hash computation.

**P2-2. `block_burn` float truncation — FIXED**

Added `round()` before `::number(38,0)` cast: `round(rb.trx_burned * 1e6)::number(38,0)`.

**P2-3. `transactions_count` type consistency — FIXED**

Changed from `number(9,0)` to `number(38,0)` in RAW blocks for consistency.

**P2-4. Unified fee layer `is_gas_fee` incompatibility — NOTED (out of scope)**

Source: @0xbeamish [fee layer comment](https://github.com/Artemis-xyz/dbt/pull/3133#issuecomment-3954831794)

`fact_evm_transactions.sql` computes `(gas_used > 0 and gas_price is not null) as is_gas_fee` — FALSE for all Tron transactions since gas fields are NULL. TODO comment added to `fact_evm_transactions.sql` with recommended fix: `COALESCE(gas_used > 0 AND gas_price IS NOT NULL, tx_fee > 0)`. Must be fixed before enabling Tron in unified layer.

**P2-5. TRC20 topic construction with NULL sender/recipient — FIXED**

Added `coalesce(tt.sender, '0x' || repeat('0', 40))` before lpad to handle mint/burn edge case.

**P2-6. Redundant `lower()` in Silver events — FIXED**

Removed unnecessary `lower()` on `tx_from_address` and `tx_to_address` (already lowercased at Bronze).

---

## Phase Details

### Phase 1: Legacy Completeness

**Legacy directory:** `models/staging/tron/` — 28 files total

**Core models:** No direct `fact_tron_blocks`, `fact_tron_transactions`, or `fact_tron_events` exist in the standardized nextgen format. The legacy models are specialty analytical models.

**Tack-in analysis:** Three files matched pattern search for genesis/backfill keywords:
- `fact_tron_issued_supply_and_float.sql` — Economic analysis model (supply metrics). NOT core data.
- `fact_tron_token_transfers.sql` — Contains 1 hardcoded USDT genesis transfer (block 8418439, 2019-04-16). Single-row tack-in for token-specific analytics, not core pipeline data. SonarX may already include this data. Low priority follow-up.
- `fact_tron_stablecoin_contracts.sql` — Static lookup table. NOT core data.

**Conclusion:** No core tack-ins required. The USDT genesis transfer is a token analytics concern (separate stablecoin workflow).

### Phase 2: Source Schema Validation

**Source:** `SONARX_TRON.TRON_SHARE` — 3 views (imported data share from Sonarverse):

| Source View | Source Columns | RAW Columns (excl audit) | Match |
|-------------|---------------|--------------------------|-------|
| BLOCKS | 16 | 16 | EXACT |
| TRANSACTIONS | 56 | 56 | EXACT |
| TOKEN_TRANSFERS | 24 | 24 | EXACT |

**Verified via Snowflake INFORMATION_SCHEMA:**

**BLOCKS (16 columns):**
```
BLOCK_NUMBER(NUMBER), TIMESTAMP(NUMBER), DATETIME(TIMESTAMP_NTZ), BLOCK_HASH(TEXT),
VERSION(NUMBER), PARENT_HASH(TEXT), TX_TRIE_ROOT(TEXT), WITNESS_ADDRESS(TEXT),
WITNESS_SIGNATURE(TEXT), TRX_BURNED(FLOAT), BANDWIDTH_CONSUMPTION(FLOAT),
ENERGY_CONSUMPTION(NUMBER), TRANSACTIONS_COUNT(NUMBER), IS_REORG(BOOLEAN),
DATE_CREATED(TIMESTAMP_NTZ), DATE_UPDATED(TIMESTAMP_NTZ)
```

**TRANSACTIONS (56 columns):**
```
BLOCK_NUMBER(NUMBER), TIMESTAMP(NUMBER), DATETIME(TIMESTAMP_NTZ), BLOCK_HASH(TEXT),
TRANSACTION_INDEX(NUMBER), TRANSACTION_HASH(TEXT), CONTRACT_TYPE(TEXT),
EVM_OWNER_ADDRESS(TEXT), TRX_OWNER_ADDRESS(TEXT), EVM_CONTRACT_ADDRESS(TEXT),
TRX_CONTRACT_ADDRESS(TEXT), EVM_RECEIVER_ADDRESS(TEXT), TRX_RECEIVER_ADDRESS(TEXT),
EVM_FROM_ADDRESS(TEXT), TRX_FROM_ADDRESS(TEXT), EVM_TO_ADDRESS(TEXT),
TRX_TO_ADDRESS(TEXT), EVM_CONTRACT_CREATOR_ADDRESS(TEXT),
TRX_CONTRACT_CREATOR_ADDRESS(TEXT), EVM_ACCOUNT_ADDRESS(TEXT),
INFO_CONTRACT_RESULT(VARIANT), INFO_RESULT(TEXT), INFO_RESULT_MESSAGE(TEXT),
SOURCE_VALUE(NUMBER), VALUE(FLOAT), USD_VALUE(FLOAT), SOURCE_FEE(NUMBER),
FEE(FLOAT), USD_FEE(FLOAT), PRICE_FEE(FLOAT), FEE_LIMIT(FLOAT),
SOURCE_FEE_LIMIT(NUMBER), RECEIPT(VARIANT), EXPIRATION(NUMBER),
REF_BLOCK_BYTES(TEXT), REF_BLOCK_HASH(TEXT), TRANSACTION_TIMESTAMP(NUMBER),
TYPE_URL(TEXT), SIGNATURE(VARIANT), RET(VARIANT), RAW_DATA_HEX(TEXT),
PARAMETER_VALUE(VARIANT), PERMISSION_ID(NUMBER), SCRIPTS(VARIANT),
REF_BLOCK_NUM(NUMBER), DATA(TEXT), WITHDRAW_AMOUNT(VARIANT),
WITHDRAW_EXPIRE_AMOUNT(VARIANT), UNFREEZE_AMOUNT(VARIANT),
EXCHANGE_RECEIVED_AMOUNT(VARIANT), CANCEL_UNFREEZEV2_AMOUNT(VARIANT),
ASSET_NAME_HEX(TEXT), TOKEN_ADDRESS(TEXT), ASSET_ISSUE_ID(TEXT),
DATE_CREATED(TIMESTAMP_NTZ), DATE_UPDATED(TIMESTAMP_NTZ)
```

**TOKEN_TRANSFERS (24 columns):**
```
BLOCK_NUMBER(NUMBER), TIMESTAMP(NUMBER), DATETIME(TIMESTAMP_NTZ), BLOCK_HASH(TEXT),
TRANSACTION_INDEX(NUMBER), TRANSACTION_HASH(TEXT), LOG_INDEX(NUMBER),
INTERNAL_TRANSACTION_INDEX(NUMBER), FROM_ADDRESS(TEXT), TO_ADDRESS(TEXT),
TRX_FROM_ADDRESS(TEXT), TRX_TO_ADDRESS(TEXT), EVM_CONTRACT_ADDRESS(TEXT),
TRX_CONTRACT_ADDRESS(TEXT), EVM_TOKEN_ADDRESS(TEXT), TOKEN_ADDRESS(TEXT),
SYMBOL(TEXT), NAME(TEXT), SOURCE_VALUE(FLOAT), VALUE(FLOAT), TYPE(TEXT),
TRANSACTION_INFO_RESULT(TEXT), DATE_CREATED(TIMESTAMP_NTZ), DATE_UPDATED(TIMESTAMP_NTZ)
```

**Type casting issue (P1-1):**
- `TOKEN_TRANSFERS.SOURCE_VALUE`: Source is **FLOAT**, RAW casts to `number(38,0)`. Should keep as `::float` at RAW per 1:1 principle, move precision handling to Bronze.
- `TRANSACTIONS.SOURCE_VALUE`: Source is NUMBER, RAW casts to `number(38,0)`. Correct match.

### Phase 2.5: Medallion Architecture Compliance

| Check | Result | Notes |
|-------|--------|-------|
| RAW: No NULL padding | PASS | Zero `null::` patterns in RAW models |
| RAW: No LOWER() | PASS | Zero `lower()` calls in RAW models |
| RAW: No computed columns | PASS | No `::date as`, `md5(`, `concat_ws` in RAW models |
| RAW: No transforms | PASS | RAW keeps source column name `datetime` |
| RAW: 1:1 type fidelity | **P1** | `source_value::number(38,0)` in token_transfers — upstream is FLOAT (P1-1) |
| RAW: Consistent numeric types | P2 | `transactions_count::number(9,0)` in blocks — should be `number(38,0)` (P2-3) |
| Bronze: LOWER() on addresses | PASS | All 3 Bronze models have LOWER() calls |
| Bronze: block_date computation | PASS | All 3 models compute `block_timestamp::date as block_date` |
| Bronze: Chain metadata join | PASS | All 3 models cross join `gold_chains_metadata` |
| Bronze: source_row_hash | PASS | All 3 models use `md5(concat_ws('|', ...))` |
| Bronze: NULL padding location | PASS | 9 NULL columns in blocks, 10 in transactions — all in Bronze with comments |

### Phase 3: Bronze Layer Validation

**Transformation completeness:**

| Model | LOWER() | block_date | Chain metadata | Hash | additional_chain_metadata |
|-------|---------|------------|----------------|------|---------------------------|
| bronze_tron_blocks | Yes (1 addr) | Yes | Yes | Yes | object_construct: tron_consensus + tron_resources |
| bronze_tron_transactions | Yes (3 addrs) | Yes | Yes | Yes | object_construct: tron_transaction_data + tron_receipt + tron_addresses |
| bronze_tron_token_transfers | Yes (4 addrs) | Yes | Yes | Yes | object_construct: decoded_event_data (Tempo TIP-20 pattern) |

**Unique keys:**
- blocks: `"block_number"` (string) — CORRECT
- transactions: `"transaction_hash"` (string) — CORRECT
- token_transfers: `["transaction_hash", "event_index"]` (array) — CORRECT

**No stale override columns:** PASS — no `has_override`, `override_event_type`, or `override_decoded_log` anywhere in Tron models.

**Column audit (P1-2):**

Transactions: 56 source columns → 24 Gold columns + metadata. ~25 non-audit columns dropped at Bronze without metadata packing. See P1-2 above for full breakdown.

Token transfers: 24 source columns → 27 Gold events columns + metadata. ~5 non-audit columns dropped. See P1-2 above.

**source_row_hash quality:**
- bronze_tron_blocks: 5 fields (transactions_count, witness_address, trx_burned, bandwidth, energy) — ADEQUATE
- bronze_tron_transactions: 8 fields (from, to, value, raw_data_hex, fee, source_fee, contract_type, info_result) — raw_data_hex is expensive/immutable (P2-1)
- bronze_tron_token_transfers: 5 fields (contract, from, to, value, type) — ADEQUATE

### Phase 4: Silver Layer Validation

| Model | Status | Source | Notes |
|-------|--------|--------|-------|
| silver_tron_blocks | DISABLED | — | Gold reads from Bronze directly |
| silver_tron_transactions | DISABLED | — | Gold reads from Bronze directly |
| silver_tron_events | ACTIVE | bronze_tron_token_transfers LEFT JOIN bronze_tron_transactions | Maps token transfers to standard events schema; enriches with tx addresses |

**Silver events architecture (Tempo pattern):**
- LEFT JOIN to `bronze_tron_transactions` for: `tx_from_address`, `tx_to_address`, `origin_function_signature`, `tx_succeeded`
- Constructs synthetic EVM topics for TRC20 (Transfer event signature + padded addresses)
- TRC10/TRC721/Internal: NULL topics (decoded data in additional_chain_metadata)
- Hash chains `source_row_hash` from Bronze + tx enrichment fields — CORRECT
- `additional_chain_metadata` passthrough from Bronze — CORRECT

### Phase 5: Gold Layer Validation

| Model | Source | Macro | Columns | Warehouse |
|-------|--------|-------|---------|-----------|
| gold_tron_blocks | bronze_tron_blocks | `gold_columns('evm', 'blocks')` | 26 | NEXTGEN_TRON_MEDIUM / NEXTGEN_TRON_XL |
| gold_tron_transactions | bronze_tron_transactions | `gold_columns('evm', 'transactions')` | 24 | NEXTGEN_TRON_MEDIUM / NEXTGEN_TRON_XL |
| gold_tron_events | silver_tron_events | `gold_columns('evm', 'events')` | 27 | NEXTGEN_TRON_MEDIUM / NEXTGEN_TRON_XL |

**All Gold models use:**
- `materialized="incremental"` + `incremental_strategy="merge"` ✓
- `cluster_by=["block_date"]` ✓
- `dynamic_warehouse_prehook('NEXTGEN_TRON_MEDIUM', 'NEXTGEN_TRON_XL')` ✓
- `gold_columns()` macro (no hardcoded column lists) ✓

**No stale columns:** PASS — no override columns, no standalone `l1_fee`.

### Phase 6: Schema.yml Validation

| File | Exists | Models | Column Count | Tests |
|------|--------|--------|-------------|-------|
| raw/schema.yml | Yes | 3 models | Full column definitions with data_types | unique_combination_of_columns, not_null |
| bronze/schema.yml | Yes | 3 models | Full column definitions with data_types | equal_rowcount, timestamp_range_match, not_null, unique |
| silver/schema.yml | Yes | 3 models (2 disabled) | Full column definitions for active model | equal_rowcount, timestamp_range_match, not_null |
| gold/schema.yml | Yes | 3 models | Full column definitions | equal_rowcount, not_null, unique |

**Test coverage:**
- gold_tron_blocks: `equal_rowcount` vs bronze, `not_null` + `unique` on block_number ✓
- gold_tron_transactions: `equal_rowcount` vs bronze, `not_null` + `unique` on transaction_hash ✓
- gold_tron_events: `equal_rowcount` vs silver, `not_null` on transaction_hash + event_index ✓
- silver_tron_events: `equal_rowcount` vs bronze_token_transfers, `timestamp_range_match` ✓

### Phase 7: Project Configuration

| Config | Status | Details |
|--------|--------|---------|
| dbt_project.yml | PASS | tron/sonarx block with RAW/BRONZE/SILVER/GOLD database+schema |
| evm_chains_config.sql | PASS | `enabled: false`, `fact_types: ['blocks', 'events', 'transactions']` (no traces) |
| tron_sources.yml | PASS | SONARX_TRON.TRON_SHARE with 3 tables |

### Phase 8: Chain Seed Validation

| Field | Value | Status |
|-------|-------|--------|
| chain | tron | PASS |
| vm_type | evm | PASS |
| chain_id_format | eip155 | PASS |
| chain_id_number | 728126428 | PASS |
| native_token_symbol | TRX | PASS |
| native_token_decimals | 6 | PASS (TRX uses 6 decimals, not 18) |
| chain_type | layer-1 | PASS |
| chain_category | smart-contracts | PASS |
| coingecko_id | tron | PASS |
| block_explorer_url | https://tronscan.org | PASS |
| is_stablecoin_supported | TRUE | PASS |
| is_active | TRUE | PASS |

### Phase 9: Protocol Contracts Validation

**5 stablecoin contracts added (all `tvm`/`trc20` format, T-prefix lowercase addresses):**

| Protocol | Symbol | Address | Decimals | Status |
|----------|--------|---------|----------|--------|
| circle | USDC | tekxitehnzsmse2xqrbj4w32run966rdz8 | 6 | PASS |
| tether | USDT | tr7nhqjekqxgtci8q8zy4pl8otszgjlj6t | 6 | PASS |
| trueusd | TUSD | tupmherzl2fhh4svnulabnkloks4gjc1f4 | 18 | PASS |
| tron_dao | USDD | txdk8mbtrbxeyumnss83cfkpayyt8xwv9hz | 18 | PASS |
| wlfi | USD1 | tpfqcbaaamumcsvrcqpaq9qnzkhmuolr6rc | 18 | PASS |

**Protocol seed cross-check:**
- `wlfi` added to protocols_seed.csv — PASS (x_handle confirmed: `worldlibertyfi`)
- All other protocol_codes (circle, tether, trueusd, tron_dao) pre-exist — PASS

### Phase 10: Functional Validation

| Check | Status | Details |
|-------|--------|---------|
| All layers build (test mode) | PASS | All RAW/Bronze/Silver/Gold models build successfully |
| Pipeline tests | PASS | 35/35 tests pass (10 RAW + 12 Bronze + 4 Silver + 9 Gold) |
| UNION ALL compatible (blocks) | PASS | Verified against Ethereum Gold blocks |
| UNION ALL compatible (transactions) | PASS | Verified against Ethereum Gold transactions |
| UNION ALL compatible (events) | PASS | Verified against Ethereum Gold events |
| Row counts match across layers | PASS | blocks=52,270, txns=17,527,708, events=4,891,001 |

## additional_chain_metadata Deep Dive

### Blocks: `tron_consensus` + `tron_resources`

```sql
object_construct_keep_null(
    'tron_consensus', object_construct_keep_null(
        'version', rb.version,
        'witness_signature', rb.witness_signature,
        'is_reorg', rb.is_reorg
    ),
    'tron_resources', object_construct_keep_null(
        'bandwidth_consumption', rb.bandwidth_consumption,
        'energy_consumption', rb.energy_consumption
    )
)
```

- NOT in source_row_hash computation (correct)
- Passed through to Gold via `gold_columns('evm', 'blocks')` macro

### Transactions: `tron_transaction_data` + `tron_receipt` + `tron_addresses`

```sql
object_construct_keep_null(
    'tron_transaction_data', object_construct_keep_null(
        'contract_type', rt.contract_type,
        'info_result', rt.info_result,
        'info_result_message', rt.info_result_message,
        'fee_limit_trx', rt.fee_limit,
        'usd_fee', rt.usd_fee,
        'usd_value', rt.usd_value,
        'permission_id', rt.permission_id,
        'type_url', rt.type_url
    ),
    'tron_receipt', rt.receipt,
    'tron_addresses', object_construct_keep_null(
        'trx_owner_address', rt.trx_owner_address,
        'trx_from_address', rt.trx_from_address,
        'trx_to_address', rt.trx_to_address,
        'trx_contract_address', rt.trx_contract_address,
        'trx_receiver_address', rt.trx_receiver_address
    )
)
```

- NOT in source_row_hash computation (correct)
- Preserves T-prefix addresses in `tron_addresses` domain for downstream consumers
- Tron is L1 — no `l1_settlement_data` domain (correct, N/A for L1 chains)
- **Missing domains (P1-2):** ~25 columns not packed. See recommendations above.

### Token Transfers / Events: `decoded_event_data`

```sql
object_construct_keep_null(
    'decoded_event_data', object_construct_keep_null(
        'event_type', lower(rt.type) || '_transfer',
        'decoded_log', object_construct(
            'from', lower(rt.from_address),
            'to', lower(rt.to_address),
            'value', rt.source_value,              -- ATOMIC UNITS (P1-4 fix)
            'value_human', rt.value,               -- human-readable (free from SonarX)
            'symbol', rt.symbol,
            'token_name', rt.name,
            'token_address', lower(coalesce(       -- hex-only filter (P1-3 fix)
                case when rt.evm_token_address like '0x%' then rt.evm_token_address end,
                rt.evm_contract_address
            )),
            'trx_token_address', rt.token_address  -- preserves numeric TRC10 TokenIds
        )
    ),
    'tron_transfer_metadata', object_construct_keep_null(
        'block_hash', rt.block_hash,
        'internal_transaction_index', rt.internal_transaction_index,
        'transaction_info_result', rt.transaction_info_result,
        'trx_from_address', rt.trx_from_address,
        'trx_to_address', rt.trx_to_address,
        'trx_contract_address', rt.trx_contract_address
    )
)
```

- Constructed at Bronze (bronze_tron_token_transfers), passed through Silver → Gold
- Mirrors Tempo TIP-20 pattern (`additional_chain_metadata:decoded_event_data`)
- NOT in source_row_hash computation (correct)
- `tron_transfer_metadata` preserves TRX-format columns not mapped to standard schema
- `trx_token_address` preserves native TokenId for TRC10 (numeric) and T-prefix for TRC20

## Issues Fixed in Prior Rounds

1. **[FIXED] `origin_function_signature` extracted from `parameter_value:data`** (was `raw_data_hex` protobuf)
2. **[FIXED] `input_data` derived from `parameter_value:data`** (same root cause)
3. **[FIXED] `source_value` cast to `number(38,0)` in RAW transactions** (correct — source is NUMBER)
4. **[FIXED] `block_burn` TRX → Sun conversion** (multiply by 1e6)
5. **[FIXED] Warehouse naming** NEXTGEN_TRON_MEDIUM / NEXTGEN_TRON_XL
6. **[FIXED] `equal_rowcount` test on gold_tron_events** (vs silver_tron_events)
7. **[FIXED] Pipeline tests on silver_tron_events** (equal_rowcount + timestamp_range_match)
8. **[FIXED] WLFI Twitter URL typo** (worldlabortyfi → worldlibertyfi)
9. **[FIXED] RAW datetime rename moved to Bronze**
10. **[FIXED] Gold events column count comment** (25 → 27)

## Legacy Model Data Gap Assessment

All legacy models at `models/staging/tron/` were traced to their upstream sources:

| Legacy Model | Ultimate Source | Data Gap? | Nextgen Placement |
|-------------|---------------|-----------|-------------------|
| fact_tron_transactions_v2 | SonarX TRANSACTIONS | No (derivation) | Already in Gold transactions |
| fact_tron_token_transfers | SonarX TOKEN_TRANSFERS | No (derivation) | Already in Gold events |
| fact_tron_erc20_transfer_logs | PROD_LANDING (stale) | No (stale source) | Superseded by SonarX token transfers |
| fact_tron_erc20_transfer_decoded_logs | PROD_LANDING (stale) | No (stale source) | Superseded |
| fact_tron_stablecoin_* (7 models) | fact_tron_token_transfers + seeds | No (derivation) | Decoded events layer (post-Gold) |
| fact_tron_p2p_* (4 models) | fact_tron_token_transfers | No (derivation) | Decoded events layer (post-Gold) |
| fact_tron_address_balances/credits/debits | fact_tron_token_transfers | No (derivation) | Balances layer (post-Gold) |
| fact_tron_issued_supply_and_float | Hardcoded GENERATOR + seeds | No (external data) | Seed CSVs / analytics layer |
| fact_tron_mints_and_burns | fact_tron_token_transfers | No (derivation) | Decoded events layer |
| fact_tron_rolling_active_addresses | fact_tron_transactions_v2 | No (derivation) | Analytics/metrics layer |
| fact_tron_token_incentives | Hardcoded VALUES | No (external data) | Seed CSVs |

**Conclusion:** Zero true data gaps. All legacy models are derivations built on top of transaction and token transfer data that is already captured in the nextgen Gold layer. The bottleneck for legacy metrics parity is the decoded events layer (post-Gold), not the core pipeline.

## Recommendations

1. **Fix P1-1:** Revert `source_value` to `::float` at RAW, handle precision at Bronze
2. **Fix P1-2:** Pack dropped columns into `additional_chain_metadata` domains at Bronze (transactions + token_transfers)
3. **Fix P2-1:** Remove `raw_data_hex` from transactions `source_row_hash`
4. **Fix P2-2:** Add `round()` to `block_burn` conversion
5. **Fix P2-3:** Change `transactions_count` to `number(38,0)` at RAW
6. **Track P2-4:** Fix `is_gas_fee` in unified layer before enabling Tron
7. Ensure NEXTGEN_TRON_MEDIUM and NEXTGEN_TRON_XL warehouses exist before running post-merge commands
8. Toggle `enabled: true` in `evm_chains_config.sql` when ready for unified UNION ALL inclusion
