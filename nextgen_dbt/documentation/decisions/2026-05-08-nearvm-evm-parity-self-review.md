# NEARVM ↔ EVM pattern parity self-review (2026-05-08)

**Status:** decided. Authored as part of the NEAR onboarding PR (`akhil/nextgen-near`,
PR #4055). Mirrors the audit pattern Akhil already shipped for stellar / ripple
non-EVM cohorts.

## Why this exists

NEAR is non-EVM (account-based, async receipt-based execution). The structural
shape of `nextgen_dbt/models/chains/nearvm/` therefore cannot mirror
`models/chains/evm/` 1:1 — but the pattern decisions should be *deliberate*,
not accidental. This document enumerates where NEARVM aligns with the EVM
template, where it diverges, and *why* — so future reviewers can tell intent
from drift.

The closest non-EVM precedent inside this repo is `models/chains/svm/`
(Solana, Flipside-sourced, account-based, no log/trace surface). NEARVM
follows SVM's pattern wherever the upstream data shape aligns.

## Structural alignment — chain layer (`models/chains/nearvm/`)

| Concern              | EVM                                                 | NEARVM                                                  | Verdict |
| -------------------- | --------------------------------------------------- | ------------------------------------------------------- | ------- |
| Per-chain dir        | `chains/evm/<chain>/<source>/{raw,bronze,silver,gold}/` | `chains/nearvm/near/flipside/{raw,bronze,gold}/`        | aligned (ex. silver — see divergences) |
| Cross-chain rollup   | `chains/evm/_all/fact_evm_<fact>.sql`               | `chains/nearvm/_all/fact_nearvm_<fact>.sql`             | aligned |
| Config macro         | `evm_chains_config()` (multi-chain)                 | `nearvm_chains_config()` (single chain today)           | aligned shape; ready for Aurora etc. |
| Lookback gating      | `get_lookback_days()` + `build_date_pred_filter`    | same                                                    | aligned |
| Watermark tracking   | `int_metadata_recency` consumes config              | same                                                    | aligned |
| Dynamic warehouse    | `dynamic_warehouse_prehook(...)`                    | same (`NEXTGEN_NEAR_LARGE` → `NEXTGEN_NEAR_2XL`)        | aligned |
| Clustering post-hook | `set_clustering_key(['block_date'])`                | same                                                    | aligned |
| Materialization      | bronze: incremental (delete+insert on date+chain) ; gold: view | same | aligned |
| `additional_chain_metadata` envelope | per-chain JSON sidecar on bronze       | same (carries NEAR-specific fields — see divergences)   | aligned |

## Structural alignment — core layer (`models/core/nearvm/`)

Models the SVM pattern, not the EVM pattern, because NEAR/SVM share the
"single `amount` upstream, no raw/native split" data shape.

| Concern                  | EVM (`core/evm/`)                              | NEARVM (`core/nearvm/`)                                  | Verdict |
| ------------------------ | ---------------------------------------------- | -------------------------------------------------------- | ------- |
| Stablecoin fact          | `fact_evm_token_transfers` (filtered by event) | `fact_nearvm_stablecoin_token_transfers` (view filter)   | aligned with SVM (intentional — see divergences) |
| Enriched view            | `vw_evm_token_transfers_enriched`              | `vw_nearvm_stablecoin_token_transfers_enriched`          | aligned |
| Labeled view             | `vw_evm_token_transfers_labeled`               | `vw_nearvm_stablecoin_token_transfers_labeled`           | aligned |
| Pricing source           | `vw_coingecko_daily_token_observations_by_chain` (post-#4200) | same (post-#4387 sweep) | **aligned** (this PR) |
| Reserve detection (pc_from / pc_to) | yes, via gold_protocol_contracts    | yes, identical pattern                                   | aligned |
| Transfer classification  | `mint` / `burn` / `transfer` / `reserve_release` / `reserve_deposit` | identical case expression | aligned |

## Intentional divergences (NEAR ≠ EVM by data-model necessity)

These are *not* drift — they are structural differences in the upstream chain
that this PR encodes deliberately.

### 1. No `silver/` layer in NEARVM

EVM uses `silver/` for decoded events / dim-joined tables. NEARVM has no
analog because Flipside's NEAR feed (`EZ_ACTIONS`, `FACT_TOKEN_TRANSFERS`)
is already action/transfer-level — there is no "decoded log" intermediate.
SVM made the same call. Revisit if/when an upstream-decoded-call surface
emerges for NEAR.

### 2. Fact-type vocabulary: `{token_transfers, native_transfers}` instead of `{events, traces}`

EVM models internal calls as `traces` and emitted logs as `events`; on
top of those, `core/evm/` derives token-transfer facts via the decoded
`Transfer` event signature. NEAR has neither logs nor traces in the EVM
sense:
- NEP-141 fungible token transfers come straight from
  `FACT_TOKEN_TRANSFERS` (Flipside parses NEAR's call/return shape into
  transfer rows directly — no log signature to decode).
- Native NEAR transfers come from `EZ_ACTIONS` where
  `ACTION_NAME='Transfer'`. There's no internal-call/trace concept at
  this layer.

So the NEARVM fact-type vocab is `{blocks, transactions, token_transfers,
native_transfers}`. This matches SVM exactly. `nearvm_chains_config.sql`
encodes this and is enforced at compile time against `available_facts`.

### 3. Receipt grain on transfer facts

NEAR transactions are async — one signed tx generates one or more
receipts (the actual unit of execution per shard). On EVM the row grain
is `(block_number, transaction_index, log_index)`. On NEARVM:

- `gold_near_transactions` is at the **transaction grain** (one row per
  `tx_hash`).
- `gold_near_native_transfers` and `gold_near_token_transfers` are at
  the **receipt-action grain** — one row per Transfer action on a
  successful receipt. A single `tx_hash` can produce multiple rows.

This grain shift is now described in `gold/schema.yml` so downstream
consumers don't accidentally double-count when joining transactions to
transfers. Reviewer Joanna flagged this in the original cohort note as
"not surfaced in Gold contract" — this PR addresses that surfacing.

### 4. `additional_chain_metadata` carries NEAR-specific receipt fields

Bronze `bronze_near_native_transfers` packs `is_delegated`,
`receipt_predecessor_id`, `receipt_signer_id`, `receipt_id`, `tx_signer`,
`tx_receiver`, `amount_yocto`, gas fields, and `from/to_address_format`
into the JSON envelope. Rationale: under NEP-366 Delegate (meta-tx),
`tx_signer` is the relayer, not the true initiator —
`receipt_predecessor_id` is. Downstream P2P classification needs both,
so we carry them through Gold rather than forcing every consumer to
re-read `EZ_ACTIONS`.

### 5. Address shape: account-based, not 0x-hex

NEAR addresses are human-readable account names (`alice.near`) or
implicit 64-char hex accounts. They are *case-insensitive canonical
lowercase* per data-hive-mind, so the enriched view `lower()`s on the
join boundary to `gold_protocol_contracts` (which lowercases at bronze).
EVM is checksummed-but-also-lowercased — same boundary discipline. No
EOA-vs-contract distinction at the protocol level on NEAR
(`is_from_wallet` / `is_to_wallet` are NULL on the labeled view, by
design).

### 6. NEAR amount is human-readable upstream

`amount_native` is a passthrough alias of upstream `amount`, not a
decimal-adjusted derivation, because Flipside's NEAR feed already
divides `yoctoNEAR / 1e24`. The yoctoNEAR raw value is preserved in
`additional_chain_metadata.amount_yocto` for callers that need the
NUMBER(38,0) integer (e.g. supply-conservation checks, hash audits).
This matches SVM's stance on `amount` (also pre-decimal-adjusted) and
diverges from EVM's `amount_raw → amount_native → amount_usd` triple.

### 7. Cube column-shape

`agg_daily_nearvm_token_transfer_metrics` follows the per-VM cube
template. Accepted column-shape divergences from EVM: `amount` (no
raw/native split), `symbol` (alias of `token_symbol`). Same divergences
SVM accepted — flagged in the enriched view's NAMING NOTE so consumers
can map across cubes deterministically.

## Chain identifier — single source of truth

This PR's blocker fix (commit `774f32d`) reverted `chain = 'near-protocol'`
back to `chain = 'near'` across the four bronze NEAR models and
`nearvm_chains_config`. As of this PR:

- `chains_seed.csv` carries one `near` row (the canonical row from #4367,
  `chain=near, vm_type=near, coingecko_id=near`). The legacy
  `chain=near-protocol` row that pre-dated #4367 has been removed in
  this PR — main's #4367 superseded it.
- All NEARVM dbt models filter `chain = 'near'`.
- Legacy `macros/p2p/filter_p2p_token_transfers.sql` keeps
  `chain = 'near-protocol'` because it queries
  `dim_coingecko_token_map`, where `near-protocol` is the CoinGecko
  identifier (kept by main; not this PR's concern).
- Non-dbt: a `near-protocol` reference may still exist in gokustats
  Dagster asset keys for the legacy pipeline. Tracked separately —
  outside this dbt repo.

## Out-of-scope items flagged for follow-up

Listed here so reviewers can see they were considered, not missed:

- **gokustats `nearvm_core` group not selected by any Dagster job.** Not
  a dbt-side issue — Dagster job-selection lives in the gokustats repo.
  Flagged in the PR description; will land as a separate gokustats PR.
- **`universe_drift` test hardcodes `near-protocol`.** Pre-existing
  noise on the 4 chains called out in `legacy_nextgen_mapping.md` (near,
  ton, stellar, ripple). Out of scope for chain-onboarding PRs by team
  convention.
- **`coingecko_token_prices/README.md`** examples reference
  `near-protocol`. Correct — those refer to the upstream CoinGecko
  `chain` column, not the canonical artemis chain identifier. Left
  as-is.
