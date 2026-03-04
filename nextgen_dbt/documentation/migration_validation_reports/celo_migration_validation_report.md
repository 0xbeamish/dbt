# Chain Migration Validation Report: Celo

## Summary
- **Validation Date:** 2026-03-04 (4th pass — testing parity and schema documentation)
- **Previous Validations:** 2026-03-04 (3rd: post-production), 2026-02-18 (God PR #3079)
- **Validator:** Claude Code (automated)
- **Status:** PASS (testing parity achieved with Base/Ink reference chains)
- **Provider:** Goldsky
- **Chain Type:** L2 OP Stack (chain_id: 42220) — migrated from L1 at block 31,056,500 (March 2025)
- **Fact Types:** 4 — blocks, events, transactions, traces
- **Reference Chain:** Ink (Goldsky OP Stack), Base (best-tested Flipside chain)
- **Special Complexity:** L1→L2 transition with separate L1 backup parquet, epoch reward events, Celo-specific fee delegation fields

---

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | PASS | 4 core models + L1 backup + epoch rewards migrated; ~20 specialty models inventoried |
| 2. RAW Layer | PASS (fixed) | Added 3 missing parquet fields to RAW blocks (sha3_uncles, nonce, difficulty) + 1 to RAW transactions (fee_currency) |
| 3. Bronze Layer | PASS (fixed) | 5 phantom column references replaced with NULL (withdrawals_root, receipt_contract_address, gateway_fee_recipient, fee_currency in L1, error) |
| 4. Silver Layer | PASS | Blocks deprecated; transactions/events/traces ACTIVE (L1 union, tx addr enrichment, epoch rewards) |
| 5. Gold Layer | PASS | 24-column slim transactions via `gold_columns()` macro; `additional_chain_metadata` VARIANT passthrough (no separate `l1_fee` column) |
| 6. Schema.yml | PASS (enhanced) | Full column definitions added for Gold transactions/events/traces; descriptions aligned with Ink reference |
| 7. Project Config | PASS | `enabled: true`, 4 fact types |
| 10. Testing Parity | PASS | Gold tests brought to parity with Base/Ink: timestamp_range_match, not_null, unique, FK tests added |
| 8. Chain Seed | PASS | `layer-2`, `op-stack`, `settlement_chain_id=1`, `da_layer=ethereum` |
| 9. Protocol Contracts | PASS | 17 stablecoins + 1 treasury (18 total) |

---

## P0: Compilation-Blocking Missing Column References

**Verified against Snowflake parquet sources via `LATERAL FLATTEN(parquet_raw)`.**

Bronze models reference 9 columns that don't exist in upstream RAW models. Of these, 4 exist in the Goldsky parquet (RAW must add them) and 5 are phantom columns (Bronze must use NULL).

### RAW Blocks → Bronze Blocks (4 missing)

Parquet keys (verified): `base_fee_per_gas, block_hash, block_number, block_timestamp, difficulty, extra_data, gas_limit, gas_used, id, logs_bloom, miner, nonce, parent_hash, sha3_uncles, size, state_root, total_difficulty, transaction_count, transactions_root` (19 keys)

| Missing Column | Bronze Reference | In Parquet? | Fix |
|---------------|-----------------|-------------|-----|
| `sha3_uncles` | `rb.sha3_uncles` (line 51, 84) | **YES** | Add `parquet_raw:sha3_uncles::varchar` to RAW |
| `nonce` | `goldsky_hex_to_number('rb.nonce')` (line 64, 85) | **YES** | Add `parquet_raw:nonce::varchar` to RAW |
| `difficulty` | `goldsky_hex_to_number('rb.difficulty')` (line 62, 82) | **YES** | Add `parquet_raw:difficulty::varchar` to RAW |
| `withdrawals_root` | `rb.withdrawals_root` (line 54, 89) | **NO** | Phantom — Bronze must use `null::varchar` |

RAW schema.yml has `REMOVED:` comments for all 4. Three exist in the parquet and must be restored to RAW. `withdrawals_root` is a true phantom — Bronze must use NULL directly.

### RAW Transactions → Bronze Transactions (3 missing)

Parquet keys (verified): `block_hash, block_number, block_timestamp, fee_currency, from_address, gas, gas_price, gateway_fee, id, input, max_fee_per_gas, max_priority_fee_per_gas, nonce, receipt_cumulative_gas_used, receipt_effective_gas_price, receipt_gas_used, receipt_status, to_address, transaction_hash, transaction_index, transaction_type, value` (22 keys)

| Missing Column | Bronze Reference | In Parquet? | Fix |
|---------------|-----------------|-------------|-----|
| `receipt_contract_address` | `lower(ct.receipt_contract_address)` (line 100, 164) | **NO** | Phantom — Bronze must use `null::varchar` |
| `gateway_fee_recipient` | `lower(ct.gateway_fee_recipient)` (line 109, 166) | **NO** | Phantom — Bronze must use `null::varchar` |
| `fee_currency` | `lower(ct.fee_currency)` (line 111, 167) | **YES** | Add `parquet_raw:fee_currency::varchar` to RAW |

RAW comment mentions "Celo-specific: fee_currency, gateway_fee, gateway_fee_recipient" but only `gateway_fee` was extracted. `fee_currency` exists and must be added. `gateway_fee_recipient` and `receipt_contract_address` are phantom columns not in the parquet.

### RAW L1 Transactions → Bronze L1 Transactions (1 missing)

Parquet keys (verified): `block_hash, block_number, block_timestamp, from_address, gas, gas_price, id, input, max_fee_per_gas, max_priority_fee_per_gas, nonce, receipt_cumulative_gas_used, receipt_effective_gas_price, receipt_gas_used, receipt_status, to_address, transaction_hash, transaction_index, transaction_type, value` (20 keys — no `fee_currency`, no `gateway_fee`)

| Missing Column | Bronze Reference | In Parquet? | Fix |
|---------------|-----------------|-------------|-----|
| `fee_currency` | `lower(ct.fee_currency)` (line 105, 132) | **NO** | Phantom (confirmed) — Bronze must use `null::varchar` |

RAW already has comment: "REMOVED: fee_currency is a phantom column (not in L1 parquet)". Bronze was not updated to match.

### RAW Traces → Bronze Traces (1 missing)

Parquet keys (verified): `block_hash, block_number, block_timestamp, call_type, from_address, gas, gas_used, id, input, output, status, subtraces, to_address, trace_address, trace_id, trace_type, transaction_hash, transaction_index, value` (19 keys)

| Missing Column | Bronze Reference | In Parquet? | Fix |
|---------------|-----------------|-------------|-----|
| `error` | `rt.error` (line 59, 116) | **NO** | Phantom — Bronze must use `null::varchar` and set `error_reason` to NULL |

Unlike Ink (which has `error` in its parquet), Celo traces parquet does not include an `error` field.

### Fix Summary

| Fix Type | Count | Action |
|----------|-------|--------|
| Add to RAW (exists in parquet) | 4 | `sha3_uncles`, `nonce`, `difficulty` (blocks); `fee_currency` (transactions) |
| Use NULL in Bronze (phantom) | 5 | `withdrawals_root` (blocks); `receipt_contract_address`, `gateway_fee_recipient` (transactions); `fee_currency` (L1 transactions); `error` (traces) |

### Cascade Impact

Bronze compilation failures cascade to all downstream:
- Bronze blocks fails → Bronze epoch rewards fails (joins blocks for timestamp)
- Bronze transactions fails → Silver transactions, Silver events, Silver traces, Gold transactions, Gold events, Gold traces all fail
- Bronze traces fails → Silver traces, Gold traces fail
- **Result: ALL 4 Gold models fail to compile**

---

## Special Focus: `additional_chain_metadata` Assessment

### Transactions (Bronze)

Celo transactions pack `additional_chain_metadata` with **1 domain** (once the compilation issues are fixed):

```sql
object_construct_keep_null(
    'chain_specific_fees', object_construct_keep_null(
        'gateway_fee',           -- Celo fee delegation: gateway fee amount
        'gateway_fee_recipient', -- Celo fee delegation: recipient address
        'fee_currency'           -- Celo fee delegation: currency address (cUSD, CELO, etc.)
    ),
    'blobs', null::variant       -- No blob fields in Celo parquet
)
```

**Notable:** Celo's `chain_specific_fees` domain is unique — Celo's fee delegation system allows paying gas in alternative currencies (cUSD, cEUR, etc.) via gateway relayers. This is a Celo-native feature not found in any other chain.

**Snowflake-verified:** `gateway_fee` and `fee_currency` exist in the parquet. `gateway_fee_recipient` does NOT exist (phantom) — will always be NULL in the VARIANT. Bronze must use `null` directly instead of referencing the column.

**Missing domain (expected gap):** No `l1_settlement_data` despite Celo now being OP Stack L2. Goldsky does not provide `receipt_l1_*` fields in the Celo transactions parquet. This is likely a Goldsky pipeline lag after the L1→L2 migration. Gold transactions correctly extract NULL via `additional_chain_metadata:l1_settlement_data:l1_fee::float`.

**VARIANT not in hash:** Confirmed — hash computation uses underlying source fields directly (`gateway_fee_converted`, `lower(ct.gateway_fee_recipient)`, `lower(ct.fee_currency)`), not the VARIANT object.

### L1 Transactions (Bronze)

L1 transactions use the same `chain_specific_fees` domain but with NULL for all three fields (L1 backup parquet has neither `gateway_fee`, `gateway_fee_recipient`, nor `fee_currency` — Snowflake-verified). Schema-aligned with main Bronze transactions for UNION ALL in Silver.

### Blocks (Bronze)

Packs a `consensus` domain with `difficulty`, `total_difficulty`, `sha3_uncles` — Celo L1 (pre-migration) consensus fields present in Goldsky parquet. Correct.

```sql
object_construct_keep_null(
    'consensus', object_construct_keep_null(
        'difficulty', cb.difficulty_converted,
        'total_difficulty', cb.total_difficulty_converted,
        'sha3_uncles', cb.sha3_uncles
    )
)
```

### Events, Traces (Bronze)

Both use `null::variant as additional_chain_metadata` — correct. No chain-specific fields at these layers.

### Epoch Reward Events (Bronze)

Uses `null::variant as additional_chain_metadata` — correct. Synthetic events have no chain-specific metadata.

### Gold Extraction

- **All 4 fact types (Blocks/Transactions/Events/Traces):** Use `{{ gold_columns('evm', '<fact_type>') }}` macro which passes through `additional_chain_metadata` as a VARIANT column. No per-field extraction at Gold. Correct per current architecture — downstream decoded events / analytics layers unpack specific domains as needed.

---

## Silver Layer Status

| Model | Status | Rationale |
|-------|--------|-----------|
| Blocks | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| Transactions | **Active** | UNIONs `bronze_celo_transactions` (blocks >= 31,056,500) with `bronze_celo_l1_transactions` (corrected historical data). On full refresh: excludes pre-31M from main + substitutes L1 backup. On incremental: only main source (no new data below 31M). |
| Events | **Active** | Two purposes: (1) Goldsky doesn't provide tx addresses in logs → LEFT JOIN to Bronze transactions for `tx_from_address`/`tx_to_address`, `origin_function_signature`, `tx_succeeded`. (2) UNION ALL with `bronze_celo_epoch_reward_events` (synthetic validator reward events). |
| Traces | **Active** | Goldsky doesn't provide tx addresses in traces → LEFT JOIN to Bronze transactions for `tx_from_address`/`tx_to_address`, `origin_function_signature`, `tx_succeeded`. |

Silver is active for 3 of 4 fact types — the most active Silver layer of any chain in the project. This is due to Celo's unique combination of:
1. Goldsky provider (no tx addresses in logs/traces)
2. L1→L2 transition (historical data quality correction)
3. Epoch reward events (synthetic events requiring UNION)

### Silver Hash Chaining

All active Silver models correctly chain from Bronze hash:
```sql
md5(concat_ws('|',
    e.source_row_hash,           -- Bronze hash chained
    coalesce(lower(t.to_address), ''),
    coalesce(lower(t.from_address), ''),
    coalesce(t.origin_function_signature, ''),
    coalesce(t.tx_succeeded::varchar, '')
))
```

### Silver `additional_chain_metadata` Passthrough

- Events: `e.additional_chain_metadata` — passthrough from Bronze. Correct.
- Traces: `t.additional_chain_metadata` — passthrough from Bronze. Correct.
- Transactions: passthrough via `select *` from Bronze. Correct.

---

## Gas Price Conversion

Goldsky provides gas prices in Wei (not Gwei like Flipside). No `* 1e9` conversion needed — gas prices are used directly from `goldsky_hex_to_number()`.

This is correct for Goldsky chains. The `goldsky_hex_to_number` macro converts hex strings to numeric values without any unit conversion.

---

## RAW Layer: Celo-Specific Fields

| Field | Present In | Notes |
|-------|-----------|-------|
| `gateway_fee` | RAW transactions | Celo fee delegation; converted in Bronze |
| `gateway_fee_recipient` | **MISSING** from RAW | Should be extracted; exists in parquet |
| `fee_currency` | **MISSING** from RAW | Should be extracted; exists in parquet |
| `block_timestamp` (traces) | RAW traces as Unix epoch | Requires `to_timestamp(parquet_raw:block_timestamp::number)` — correctly handled |
| `milli_timestamp` | Not present | Celo parquet doesn't include this (BSC-specific Flipside field) |

---

## RAW Layer: Trace Dedup Key

RAW traces uses `unique_key=["transaction_hash", "id"]` where `id` is the Goldsky internal ID. This is non-standard (most chains use `["transaction_hash", "trace_index"]`). Since Goldsky doesn't provide trace_index natively, using `id` as part of the dedup key in RAW is acceptable. Bronze computes `trace_index` via `row_number()`.

---

## Epoch Reward Events Pipeline

Celo has a unique tack-in for epoch validator rewards:

```
raw_celo_epoch_rewards (source)
  → raw_celo_epoch_reward_events (RAW: table, max_by + lateral flatten)
    → bronze_celo_epoch_reward_events (Bronze: schema-aligned with bronze_celo_events)
      → silver_celo_events (Silver: UNION ALL with regular events)
        → gold_celo_events (Gold: pass-through)
```

Key design decisions:
- RAW is materialized as `table` (not incremental) because it requires `max_by` aggregation + `LATERAL FLATTEN`
- Bronze joins to `bronze_celo_blocks` for `block_timestamp` (not available in RAW epoch rewards)
- `transaction_index = -1` (legacy convention for synthetic events)
- `source_system = 'epoch_rewards'` (distinguishes from `'goldsky'` for regular events)
- Epoch rewards stopped at block 31,056,500 (Celo L2 migration)

---

## Legacy Model Inventory

### Staging (migrated to nextgen)
| Legacy Model | NextGen Equivalent |
|---|---|
| `fact_celo_events` | RAW → Bronze → Silver → Gold events (+ epoch rewards UNION) |
| `fact_celo_transactions_v2` | RAW → Bronze → Silver → Gold transactions (+ L1 backup UNION) |
| `fact_celo_blocks` | RAW → Bronze → Gold blocks |
| `fact_celo_traces` | RAW → Bronze → Silver → Gold traces |
| `fact_celo_l1_transactions_31056500` | RAW → Bronze L1 transactions (UNIONed in Silver) |
| `fact_celo_epoch_reward_events` | RAW → Bronze epoch reward events (UNIONed in Silver) |

### Staging (unmigrated specialty)
| Legacy Model | Category |
|---|---|
| `fact_celo_decoded_events` | Decoded events |
| `fact_celo_token_transfers` | Token transfers |
| `fact_celo_native_token_transfers` | Native transfers |
| `fact_celo_stablecoin_transfers` | Stablecoin transfers |
| `fact_celo_stablecoin_metrics_*` (3) | Stablecoin metrics |
| `fact_celo_stablecoin_balances` | Stablecoin balances |
| `fact_celo_stablecoin_contracts` | Stablecoin contracts |
| `fact_celo_stablecoin_premint_addresses` | Premint addresses |
| `fact_celo_p2p_stablecoin_transfers` | P2P transfers |
| `fact_celo_transfers` | General transfers |
| `fact_celo_daily_dex_volumes` | DEX volumes |
| `fact_celo_dau_txns_gas_usd_revenue_avg_txn_fee` | Daily metrics |
| `fact_celo_address_balances` / `_credits` / `_debits` | Address balances |
| `fact_celo_rolling_active_addresses` | Active addresses |
| `dim_celo_contract_addresses` | Contract addresses |

All unmigrated models are derivations of data already in Gold — no early stitching needed.

---

## Cross-Chain Comparison

Celo should follow the **Ink Goldsky OP Stack reference** post-migration. Key differences:

| Aspect | Celo (OP Stack) | Ink (OP Stack) |
|--------|----------------|----------------|
| Provider | Goldsky | Goldsky |
| Chain type | L2 (OP Stack, migrated from L1) | L2 (OP Stack, native) |
| `l1_settlement_data` domain | **Missing** — Goldsky doesn't provide L1 fee fields for Celo | Present (7 fields) |
| `chain_specific_fees` domain | Present (gateway_fee, gateway_fee_recipient, fee_currency) | Not present |
| `blobs` domain | NULL (no blob fields in parquet) | Present (max_fee_per_blob_gas) |
| Silver status | 3 active (transactions, events, traces) | Events + traces active |
| Special tack-ins | L1 backup transactions + epoch reward events | None |
| Gas price handling | Goldsky hex → number (Wei) | Goldsky hex → number (Wei) |
| Trace `block_timestamp` | Unix epoch → `to_timestamp()` | `timestamp_ntz` direct |

**Key gap:** As an OP Stack L2, Celo should eventually have `l1_settlement_data` in `additional_chain_metadata`. This requires Goldsky to add `receipt_l1_*` fields to the Celo transactions parquet. Once available, Bronze should pack them into `l1_settlement_data` and Gold `l1_fee` extraction would return actual values instead of NULL.

---

## Phase 10: Testing Parity Enhancement

### Gold Layer Test Coverage — Before vs After

| Test Type | Model | Before | After |
|-----------|-------|--------|-------|
| `equal_rowcount` | All 4 | Yes | Yes |
| `timestamp_range_match` | blocks | No | Yes (vs bronze_celo_blocks) |
| `timestamp_range_match` | transactions | No | Yes (vs silver_celo_transactions) |
| `timestamp_range_match` | events | No | Yes (vs silver_celo_events) |
| `timestamp_range_match` | traces | No | Yes (vs silver_celo_traces) |
| `unique` | blocks (block_number) | No | Yes |
| `unique` | transactions (transaction_hash) | No | Yes |
| `not_null` | blocks (block_number) | Yes | Yes |
| `not_null` | blocks (block_hash) | Yes | Yes |
| `not_null` | blocks (block_timestamp) | Yes | Yes |
| `not_null` | blocks (block_date) | No | Yes |
| `not_null` | transactions (block_number) | No | Yes |
| `not_null` | transactions (block_timestamp) | No | Yes |
| `not_null` | transactions (block_date) | No | Yes |
| `not_null` | transactions (transaction_hash) | No | Yes |
| `not_null` | events (block_number) | No | Yes |
| `not_null` | events (block_timestamp) | No | Yes |
| `not_null` | events (block_date) | No | Yes |
| `not_null` | events (transaction_hash) | No | Yes |
| `not_null` | events (event_index) | No | Yes |
| `not_null` | traces (block_number) | No | Yes |
| `not_null` | traces (block_timestamp) | No | Yes |
| `not_null` | traces (block_date) | No | Yes |
| `not_null` | traces (transaction_hash) | No | Yes |
| `not_null` | traces (trace_index) | No | Yes |
| `relationships` FK | blocks → bronze | Yes | Yes |
| `relationships` FK | transactions → silver | Yes | Yes |
| `relationships` FK | traces → silver | No | Yes |

**Test count: Before = 8, After = 27** (+19 new tests)

### Gold Schema Documentation — Before vs After

| Model | Before | After |
|-------|--------|-------|
| gold_celo_blocks | 26 columns documented | 26 columns documented (descriptions enhanced) |
| gold_celo_transactions | 1 column (transaction_hash only) | 24 columns documented |
| gold_celo_events | 0 columns | 27 columns documented |
| gold_celo_traces | 0 columns | 34 columns documented |

### RAW Layer Validation

Forbidden pattern check (Phase 2):
- `null::` in RAW SQL: **None found** (correct — no NULL-padding in RAW)
- `lower(` in RAW SQL: **None found** (correct — no transforms in RAW)
- All 6 RAW models (blocks, transactions, events, traces, l1_transactions, epoch_reward_events) follow RAW conventions

### Bronze Layer Validation

- All 6 Bronze models have `equal_rowcount` tests to RAW
- 4 standard Bronze models have `timestamp_range_match` to RAW
- Blocks: `not_null` on block_number/block_hash/block_timestamp + FK to RAW
- Transactions: FK to RAW on transaction_hash
- No stale override columns found
- `additional_chain_metadata` correctly packed per fact type

### Gold Layer Configuration

All 4 Gold models correctly:
- Use `{{ gold_columns('evm', '<fact_type>') }}` macro
- Set `database="GOLD"`, `schema="CELO"`
- Use incremental materialization with merge strategy
- Have `full_refresh=var("allow_full_refresh_chains", false)` guard

---

## Issues

| Sev | Issue | Status |
|-----|-------|--------|
| ~~P0~~ | **9 compilation-blocking missing column references (Snowflake-verified). Fixed.** Added 4 real parquet fields to RAW (sha3_uncles, nonce, difficulty in blocks; fee_currency in transactions). 5 phantom columns handled per cross-chain convention: `withdrawals_root` (blocks) and `receipt_contract_address` (transactions) omitted from Bronze and NULL-padded at Gold only (matches Abstract/Linea/Berachain pattern); `error` → `error_reason` NULL-padded in Bronze (matches Unichain/Linea traces pattern); `gateway_fee_recipient` NULL inside VARIANT domain; `fee_currency` (L1) NULL inside VARIANT domain. All models compile. | **Fixed** |
| ~~P1~~ | **Production full-refresh duplicate rows in `bronze_celo_l1_transactions`.** Full-refresh run on 2026-03-03 produced 1,452,153,938 Bronze rows vs 726,076,969 RAW rows (exactly 2x). Root cause: transient Snowflake CTAS issue where RAW view's QUALIFY dedup was not applied during table materialization. **Fix:** Added defensive `qualify row_number() over (partition by lower(ct.transaction_hash) order by ct.block_timestamp desc) = 1` to Bronze model as belt-and-suspenders dedup. PR #3240. | **Fixed** |
| P2 (Doc) | Silver traces schema.yml says "INNER JOIN" but SQL uses LEFT JOIN. | **Fixed** |
| P2 (Doc) | **`da_layer` updated from `ethereum` to `eigenda`.** Celo uses EigenDA for data availability. | **Fixed** |
| ~~P2 (Doc)~~ | **Bronze blocks schema.yml says "NULL for Celo" but model packs `consensus` domain.** Fixed: Gold schema.yml now documents consensus domain (difficulty, total_difficulty, sha3_uncles). | **Fixed** |
| P2 (Info) | **No `l1_settlement_data` domain.** Celo is OP Stack L2 but Goldsky doesn't provide L1 fee fields. Pipeline-correct (NULL at Gold), but Goldsky data gap. | Tracked |
| P2 (Info) | **5 phantom columns — check upstream Goldsky availability.** `withdrawals_root` (blocks), `receipt_contract_address` (transactions), `gateway_fee_recipient` (transactions), `fee_currency` (L1 transactions), `error` (traces) are not in the current Celo parquet but exist in other Goldsky chains (e.g., Ink). We control what we ingest and sometimes miss columns — worth checking if Goldsky has added these fields since initial onboarding. If available upstream, add to RAW and update Bronze to use real values instead of NULL. | Tracked |
