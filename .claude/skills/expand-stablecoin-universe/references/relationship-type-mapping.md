# Relationship-type mapping reference

Canonical translation table for the `expand-stablecoin-universe` skill. Maps each legacy authority signal into the nextgen two-filter form: `(protocol_contracts.contract_type, protocol_contracts_token_relationships.relationship_type)`.

**Source of truth:**
- `nextgen_dbt/documentation/metrics/protocol_contracts_unified_design.md` (§2.A.ii vocabulary table, §2.C MakerDAO worked example)
- `nextgen_dbt/documentation/metrics/flavors/scrubbed.md` (the `reserve_address_exclusion` umbrella applied in `_scrubbed`)

## The exclusion umbrella (what `_scrubbed` zeroes)

Per `flavors/scrubbed.md`:

- **`contract_type` IN-list** (address-level descriptive): `('treasury', 'bridge', 'peg_stability_mechanism', 'premint')` — 4 categories
- **`relationship_type` IN-list** (per-pair, on the crosswalk): `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')` — 3 categories

A row is excluded from circulating supply when BOTH filters match. The dim row's `contract_type` and the crosswalk row's `relationship_type` are independent — the design defends against single-filter misclassification.

**Discrepancy note:** `protocol_contracts_unified_design.md` §1 TL;DR lists a wider `contract_type` set (`'treasury', 'bridge', 'pegkeeper', 'premint', 'psm', 'wrapper'`). The live `_scrubbed` umbrella in `flavors/scrubbed.md` is narrower (4 values). Treat `flavors/scrubbed.md` as authority for what the production flavor actually excludes today; treat unified_design.md as authority for which `contract_type` values are *valid to assign* on the dim. The set difference (`pegkeeper`, `psm`, `wrapper`) is descriptively valid but not currently exclusion-driving under `_scrubbed`.

## Legacy → nextgen translation

### Legacy `fact_<chain>_stablecoin_premint_addresses`

Each row has columns `(contract_address, premint_address)` where `contract_address` is the stablecoin and `premint_address` is the holder.

| Output | Value |
|---|---|
| `protocol_contracts_seed.csv` row | one per `lower(premint_address)` not already in the seed for this chain |
| `contract_type` | `'premint'` |
| `protocol_code` | resolution ladder (see below) |
| `description` | comment from the legacy SQL (if parseable), e.g., `"Un-released Supply"`, `"crvUSD pegKeeper"`, `"Ethena OFT address"` |
| | |
| `protocol_contracts_token_relationships_seed.csv` row | one per `(premint_address, contract_address)` pair |
| `chain` | `<chain>` |
| `contract_address` | `lower(premint_address)` |
| `linked_chain` | `<chain>` |
| `linked_token_address` | `lower(contract_address)` |
| `relationship_type` | `'token_issuer_held'` |
| `source_identifier` | `'migrated_from_legacy_premint_addresses'` |
| `active_from` | `'1970-01-01'` |
| `active_to` | empty |
| `notes` | comment from legacy SQL, or `"Migrated from fact_<chain>_stablecoin_premint_addresses"` |

### Legacy `fact_<chain>_stablecoin_bridge_addresses`

Same shape as premint, with two cells changed:

| Output | Value |
|---|---|
| `contract_type` on `protocol_contracts_seed.csv` | `'bridge'` |
| `relationship_type` on the crosswalk | `'token_bridge_lock'` |
| `source_identifier` on the crosswalk | `'migrated_from_legacy_bridge_addresses'` |

### Legacy `fact_<chain>_stablecoin_contracts`

This is the stablecoin universe anchor — it tells you *which tokens to track*, not which addresses to exclude. No crosswalk rows from this table directly. Maps to `protocol_contracts_seed.csv` rows with `contract_type='token'`, `asset_class='stablecoin'`.

| Output | Value |
|---|---|
| `protocol_contracts_seed.csv` row | one per `lower(contract_address)` not already in the seed |
| `contract_type` | `'token'` |
| `contract_subtype` | `'erc20'` for EVM chains; per-VM equivalent for non-EVM |
| `asset_class` | `'stablecoin'` |
| `peg_currency` | `'USD'` default; refine if the stablecoin is non-USD (e.g., `'EUR'` for EURC). The legacy table doesn't carry peg metadata; default to USD and flag for review when in doubt. |
| `token_symbol`, `token_name` | from the legacy table if present; otherwise empty |
| `protocol_code` | from existing protocol mapping (e.g., `tether`, `circle`); flag if no match |

## `protocol_code` resolution ladder

Apply in order; stop at first match. If all fail, surface the row in the PR body's "Manual-review queue" section rather than guessing.

1. **Comment match against `protocols_seed.csv`**: If the source SQL has a comment like `-- Wormhole`, look for `name='wormhole'` (or alias) in `protocols_seed.csv`. Common bridge comments and their canonical `protocol_code`s:
   - `Wormhole` → `wormhole`
   - `LayerZero` / `OFT` → `layerzero` (verify in seed; may not exist yet)
   - `Stargate` → `stargate`
   - `Axelar` → `axelar`
   - `Matic Bridge` / `Polygon Bridge` → `polygon_pos` (or whatever the seed uses)
   - `Optimism` (when used as bridge context) → `optimism`
   - `Base` → `base`
   - `Arbitrum` (as bridge) → `arbitrum`
2. **Inherit from the linked stablecoin's `protocol_code`**: A premint address for USDT (`0xdac17f958d2ee523a2206206994597c13d831ec7`) inherits `protocol_code='tether'`. This is correct for actual issuer-held addresses (treasury, peg mechanism) but **wrong for cross-chain bridges**. Use this only when no bridge protocol can be inferred from the comment.
3. **Default + flag**: Set `protocol_code` to the linked stablecoin's `protocol_code` AND add the row to the PR body's "Manual-review queue" with a note: `"<address>: inherited protocol_code='<x>' from linked stablecoin; refine if it's a third-party bridge."`

## Edge cases — read before staging

### USD1 BSC bridge exemption (`legacy_methodology/supply_zeroing.md`)

Legacy hardcodes a BSC bridge address as an exception inside `stablecoin_metrics_automatic_labels.sql:25-27` for USD1 — that address holds **circulating** supply, not bridge supply, because USD1's canonical chain is BSC, not Ethereum. Don't auto-stage this as `token_bridge_lock`. If the Phase 3 macro grep surfaces it for any chain, route to the PR body's "Inline legacy macro literals" section for analyst review.

Translation when ratified: `(bsc, <usd1_holder>, bsc, <usd1_contract>, relationship_type='token_collateral_circulating')` — same crosswalk row shape as the MakerDAO PSM USDC case below. The `_circulating` suffix signals analytics-only (NOT excluded by `_scrubbed`).

### MakerDAO USDC PSM (`protocol_contracts_unified_design.md` §2.C)

The PSM contract holds USDC as collateral for DAI. Sky DssLitePsm is the same `contract_type='pegkeeper'` shape but mints DAI directly. The distinguishing fact is the `relationship_type` on the crosswalk:

- Sky DssLitePsm + DAI: `relationship_type='token_issuer_held'` → excluded under `_scrubbed`
- MakerDAO USDC PSM + USDC: `relationship_type='token_collateral_circulating'` → NOT excluded under `_scrubbed`

If a similar pegkeeper/PSM pattern appears in legacy on a new chain (rare but possible), require explicit analyst classification of whether the linked token is issuer-held or third-party collateral. Default to `token_issuer_held` is **wrong** here; flag and ask.

### Multi-token bridges

A bridge contract that locks multiple stablecoins emits **N crosswalk rows**, one per linked token. The `protocol_contracts_seed.csv` row appears once (address-uniqueness preserved). See `protocol_contracts_unified_design.md` §2.B (Polygon PoS bridge) for the canonical worked example.

Translation: legacy carries one row per `(contract_address=stablecoin, premint_address=bridge)` pair, so the natural shape already cardinality-matches. Don't deduplicate by `premint_address` when staging crosswalk rows.

### Address appears in BOTH `_premint_addresses` AND `_bridge_addresses`

Ambiguous classification — legacy disagrees with itself. Phase 2 should stage the `protocol_contracts_seed.csv` row once (use `contract_type='bridge'` as the more specific signal) and stage TWO crosswalk rows: one with `relationship_type='token_issuer_held'`, one with `relationship_type='token_bridge_lock'`. Flag both rows in the PR body for analyst arbitration. The unified design (§2.A.ii natural-key note) permits this — same `(contract_address, linked_token_address)` pair with multiple `relationship_type` values is schematically valid but warrants explicit review.

### Address already in `protocol_contracts_seed.csv` with different `contract_type`

E.g., legacy says the address is `bridge` but nextgen already has it as `treasury`. Do not overwrite — the existing row is authoritative for descriptive metadata. Add only the missing crosswalk row(s) and flag in the PR body: `"Legacy<table> implies contract_type='<X>'; nextgen seed has contract_type='<Y>'; keeping nextgen value, staging crosswalk row(s) only."`

## Operational-custody pattern (third-party flows)

A category surfaced by the Phase 3 semantic scan of solana payment models (`fact_solana_stablecoin_card_payments.sql`, `_b2b_payments.sql`, `_p2p_payments.sql`). The pattern: a contract address holds the stablecoin **as part of a partner / product / payment flow** — Exodus card deposit account holding USDC; PayPal hot wallet holding PYUSD; Fireblocks-controlled wallet; Solayer card deposit; a CEX hot wallet; a market-maker wallet.

**Distinguishing fact**: the address is NOT the issuer, NOT a bridge, NOT a wrap-mint authority. It's an **unrelated third party using the stablecoin operationally**.

**Mapping**: `relationship_type='token_collateral_circulating'` — same supply-flavor decision as the FDUSD case (counts in `circulating_supply` under `_scrubbed`, recorded for provenance + visibility). The `contract_type` on the `protocol_contracts_seed.csv` side depends on the operational role:

- Generic third-party custody → `contract_type='treasury'` is a reasonable default (the seed row says "this address holds tokens; the relationship row says how")
- CEX hot wallet → could use `contract_type='treasury'` with `protocol_code='<cex_protocol>'`
- Market-maker wallet → similar

**Required flag**: every operational-custody row goes into the PR body's "Manual-review queue" with `[REVIEW REQUIRED]`. The Agent's confidence in pattern-matching is high but the analyst must confirm the specific role (CEX vs payment processor vs partner deposit) before merging — these names are protocol-specific.

**Boundary against CEX activity labels**: very large-scale CEX-hot-wallet enumeration (hundreds of thousands of addresses per exchange) is **out of scope** for this skill. Those belong in a separate `dim_address_labels` style dim with SCD2 history. See SKILL.md "Out of scope" for the boundary. Operational-custody rows surfaced here are the **handful** of macro-literal cases where a payment flow is hardcoded in a model — not the bulk enumeration.

## Defensive defaults

- `active_from` is always `'1970-01-01'` for backfill rows. Per `protocol_contracts_unified_design.md` §2.A.ii, this column is `NOT NULL` and load-bearing for the composite natural key. Don't leave it empty.
- `active_to` is empty (open-ended) for currently-known relationships. Set a value only when legacy explicitly says the address retired (rare).
- `notes` is required for backfill rows so the PR body's reviewer can quickly see why each row exists. Source the comment from the legacy SQL; fall back to `"Migrated from fact_<chain>_stablecoin_<type>_addresses"`.
