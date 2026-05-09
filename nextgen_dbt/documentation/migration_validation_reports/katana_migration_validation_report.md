# Katana — NextGen Migration Validation Report

**Chain:** Katana (ZK Stack / Agglayer L2)
**Provider:** Dune (`ZKSYNC_DUNE.KATANA.*`)
**Linear:** ART-7547 (parent epic ART-7545)
**Branch:** `akhil/nextgen-katana`
**Validated:** 2026-04-24
**Status:** PASS (Phase H gate)

---

## TL;DR

Katana is live end-to-end through nextgen's medallion (RAW → Bronze → Gold) for **events + traces only**. Dune does not ship `BLOCKS`, `TRANSACTIONS`, or `LOGS_DECODED` for Katana, so `available_facts` and `enabled_facts` are both `['events', 'traces']` — unified `fact_evm_{blocks,transactions}` automatically skip Katana.

Day-boundary parity against the legacy `PC_DBT_DB.PROD.FACT_KATANA_EVENTS` on **2026-04-23** is exact (317,882 rows on both sides). 2026-04-24 shows higher nextgen row count because nextgen ran against fresher Dune data — legacy last refreshed mid-day. Event-field spot-check on a sample transaction confirms identical `(event_index, topic_0, contract_address)` between the two stacks.

## Phase Results

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | ZK Stack L2 on Dune, only LOGS + TRACES available; no Goldsky ingest for Katana |
| A | Source discovery | PASS | See `docs/superpowers/specs/2026-04-24-nextgen-katana-sources.md` |
| B | Seeds / config / project yml | PASS | chains_seed row, evm_chains_config entry (events + traces), dbt_project.yml block, _groups entry |
| C | Framework | N/A | EVM framework pre-exists |
| D | RAW | PASS | `raw_katana_events.sql`, `raw_katana_traces.sql`, `katana_sources.yml`, `schema.yml` |
| E | Bronze | PASS | `bronze_katana_events.sql`, `bronze_katana_traces.sql`, `schema.yml` |
| F | Silver | PASS (deprecated) | Silver stubbed disabled — sei/kaia/dune precedent; Gold reads Bronze directly |
| G | Gold | PASS | View models with `{{ gold_columns('evm', 'events'/'traces') }}`, `compare_to_legacy` test wired on events |
| H | Validation | PASS | Compile clean, dbt run landed data, parity match on full day |

## Row Counts (after `--vars '{"only_run_chains":["katana"], "test_mode":true}'` — 1-day lookback)

| Layer | Table | Rows | Date range |
|-------|-------|-----:|-----------|
| RAW   | `RAW.KATANA.FACT_EVENTS` | 621,456 | 2026-04-23 → 2026-04-24 |
| RAW   | `RAW.KATANA.FACT_TRACES` | 3,628,085 | 2026-04-23 → 2026-04-24 |
| Bronze | `BRONZE.KATANA.FACT_EVENTS` | 621,456 | 2026-04-23 → 2026-04-24 |
| Bronze | `BRONZE.KATANA.FACT_TRACES` | 3,628,085 | 2026-04-23 → 2026-04-24 |
| Gold  | `GOLD.KATANA.FACT_EVENTS` (view) | 621,456 | 2026-04-23 → 2026-04-24 |
| Gold  | `GOLD.KATANA.FACT_TRACES` (view) | 3,628,085 | 2026-04-23 → 2026-04-24 |

Bronze rowcounts = RAW rowcounts → no data loss in normalization. `date_bounded_rowcount` test is wired in schema.yml (severity: warn).

## Parity vs Legacy (`PC_DBT_DB.PROD.FACT_KATANA_EVENTS`)

| Day | Legacy | NextGen | Diff | Verdict |
|-----|-------:|--------:|-----:|---------|
| 2026-04-23 | 317,882 | 317,882 | 0 | **Exact parity** |
| 2026-04-24 | 30,008 (stale) | 303,574 | +273,566 | Legacy SLA lag — nextgen ran against fresher Dune |

Event-level spot check (tx `0x0000276040...18b7fde`, event_index 12): legacy `topic_zero`, `contract_address` and nextgen `topic_0`, `contract_address` match byte-for-byte.

Legacy uses `clean_dune_evm_events('katana')` macro (same `ZKSYNC_DUNE.KATANA.LOGS` source, same `_HEX` columns). Nextgen Bronze adds:
- `lower()` on all addresses
- `CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time)` for UTC block_timestamp
- `topics` VARIANT array construction
- `topic_data` concatenation
- `source_unique_id` = `md5(tx_hash || '|' || event_index)` (Dune doesn't provide a dedicated event id)
- `source_row_hash` excluding immutable fields and timestamps
- Chain metadata from `gold_chains_metadata` dim (`artemis_chain_id`, `chain='katana'`, `vm_type='evm'`)

## Architectural Notes

### No blocks / transactions

`ZKSYNC_DUNE.KATANA` ships only `LOGS` + `TRACES`. `BLOCKS`, `TRANSACTIONS`, `LOGS_DECODED`, `CREATION_TRACES`, `TRACES_DECODED` are absent (peer chains Kaia/Monad/Sei/Sonic have all of them). `evm_chains_config()` entry registers `available_facts=['events','traces']` → unified `fact_evm_blocks` and `fact_evm_transactions` skip Katana automatically.

If a Goldsky ingest lands later (filed with Data Eng as follow-up), a parallel `chains/evm/katana/goldsky/` tree can add blocks + transactions without touching the existing Dune models — mirrors the provider-separation precedent set by `chains/evm/*/dune/` vs `chains/evm/*/goldsky/`.

### Overflow guard on trace `value`

Dune surfaces trace `VALUE` as `FLOAT`. Failed traces can carry max-uint256 placeholder (~1.16e77) which exceeds `NUMBER(38,0)` capacity. Bronze applies:

```sql
case when rt.VALUE > 1e38 then null else (rt.VALUE / 1e18)::float end as value
```

This NULLs impossible values before the 1e18 divide — no silent FLOAT truncation on valid trace values. `value_precise_raw` uses `try_to_number(rt.VALUE_BINARY)` from the hex string to preserve full precision downstream; a NULL there on oversize values is accepted by schema.yml.

### Silver deprecated by onboarding precedent

Following the sei/dune (and kaia/dune) pattern adopted at medallion onboarding in early 2026: Silver layer is stubbed (`enabled=false`) because Dune already supplies `TX_FROM_HEX` / `TX_TO_HEX` inside `logs`, eliminating the Silver enrichment step. Gold views read Bronze directly via `{{ gold_columns('evm', ...) }}`.

### Warehouse

No chain-specific warehouses exist for Katana yet. RAW and Bronze models use the generic `NEXTGEN_EVM_SMALL` with `dynamic_warehouse_prehook('NEXTGEN_EVM_SMALL', 'NEXTGEN_EVM_XL')` for full-refresh elevation. If/when volume grows a sizing skill run (`/size-chain-warehouses`) should provision `NEXTGEN_KATANA_*`.

## Unified fact_evm_* integration

```
20:03:12 INFO [traces]: 3 chains — 1 new (katana), 2 incremental
20:03:15 INFO [events]: 28 chains — 1 new (katana), 27 incremental
```

`fact_evm_events` compiles katana into the UNION ALL ("NEW CHAIN - not in target" → full load). `fact_evm_traces` likewise. `fact_evm_blocks` / `fact_evm_transactions` correctly omit katana (gate via `enabled_facts`).

## Commands to reproduce

```bash
cd /path/to/dbt && source venv/bin/activate && source .env.local
cd nextgen_dbt

# Seed + dim
dbt seed -s chains_seed --target dev
dbt run -s +gold_chains_metadata --target dev

# Katana medallion
dbt run -s group:katana --target dev \
  --vars '{"only_run_chains": ["katana"], "test_mode": true}'

# Compile unified downstream
dbt compile -s fact_evm_events fact_evm_traces

# Parity
snowsql -c artemis -q "
  SELECT DATE(block_timestamp), COUNT(*) FROM PC_DBT_DB.PROD.FACT_KATANA_EVENTS
  WHERE DATE(block_timestamp) = '2026-04-23' GROUP BY 1;"
# → 317,882

snowsql -c artemis -q "
  SELECT block_date, COUNT(*) FROM GOLD.KATANA.FACT_EVENTS
  WHERE block_date = '2026-04-23' GROUP BY 1;"
# → 317,882  ← exact parity
```

## Follow-ups (out of scope for this PR)

1. **Goldsky ingest for Katana** — file with Data Eng to unlock blocks + transactions + decoded_events parity
2. **Dedicated `NEXTGEN_KATANA_*` warehouses** — when volume justifies
3. **Address labels** — `DIM_ALL_ADDRESSES_LABELED_GOLD` Katana coverage audit before labeled view / stablecoin parity (cap ticket)
4. **Full backfill** — test_mode 1-day window ran ~4.2M rows cleanly; a full 11.5-month backfill needs a manual `--full-refresh` (or fully_backfill_chains) on a larger warehouse before prod merge
5. **Dagster wiring** (Phase I) — add katana to `artemis_dagster/dbt_assets/snowflake_nextgen.py` asset groups
