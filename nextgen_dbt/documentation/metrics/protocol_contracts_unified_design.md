# Protocol Contracts — Unified Token-Relationships Design (target state)

**Status:** target-state design proposal; ratified by Chris.
**Ratified framing:** "Define these relationships but categorize them differently to control calculations." The crosswalk captures ALL known `(address, token)` relationships. `relationship_type` categorizes them. Different supply calculations apply different inclusion/exclusion rules based on which `relationship_type` values they treat as exclusion-relevant.
**Scope:** EVM stablecoin universe at v1; pattern generalizable to other VMs + asset classes.
**Parallel to:** the wide-cube `_all`/`_scrubbed` cutover. This design does NOT block that work — it ratifies the next phase after the cutover lands.

## TL;DR

1. **Problem**: today's `parent_contract_address` column on `gold_protocol_contracts` is a single-parent scalar. It cannot express multi-token relationships (a bridge address holding USDC + USDT + DAI; a treasury holding multiple stablecoins). Workarounds today: one row per (address, parent_token) with the address duplicated under different `protocol_contract_id`s — abuses the dim's address-uniqueness invariant. SEPARATELY, the per-address `contract_type IN ('treasury','bridge','pegkeeper','premint')` decision rule conflates "we know about this address" with "this address-token pair should be excluded from circulating supply." It cannot capture relationships we want to RECORD without excluding (e.g., MakerDAO's USDC PSM holds USDC as collateral — analytically interesting, not an exclusion signal).

2. **Target schema — crosswalk with `relationship_type` as control knob**:
   - `gold_protocol_contracts` stays the SOT for **address-level descriptive metadata** (`contract_type` like `'treasury'`/`'bridge'`/`'pegkeeper'`/`'premint'`/`'psm'`/`'wrapper'`/`'token'`, `protocol_code`, etc.). **One row per (chain, contract_address)**. `parent_contract_address` column **retires** in Phase 5. `contract_type` is descriptive (what kind of contract is this on-chain) and acts as ONE of two filter dimensions in the derivation.
   - New **`gold_protocol_contracts_token_relationships`** crosswalk: one row per `(chain, contract_address, linked_token_address, relationship_type)` capturing ANY known relationship — exclusion-relevant or not. The `relationship_type` column categorizes the relationship (per-pair semantic).

3. **Initial `relationship_type` enum (v1, extensible) — uniform `token_*` naming with circulation-status suffix**:
   - **`token_issuer_held`** — token's issuer/protocol holds this address. Reads "T (token) IS ISSUER-HELD at X (address)." Covers treasuries, reserves, premint vaults, pegkeepers. **Excluded** from `_scrubbed` circulating supply.
   - **`token_bridge_lock`** — token is bridge-locked at this address. Reads "T IS BRIDGE-LOCKED at X." Covers cross-chain bridges, L2 canonical bridges. **Excluded.**
   - **`token_wrap_mint`** — token is wrapped/minted via this address. Reads "T IS WRAPPED via X." Covers wrapper contracts (wstETH wrap of stETH, etc.) and wrap-mint authorities. **Excluded.**
   - **`token_collateral_circulating`** — token held as collateral for another protocol's logic (USDC at MakerDAO USDC PSM as DAI collateral). Captured for analytics provenance. **NOT excluded** under `_scrubbed`.
   - Future placeholders: `token_collateral_noncirculating` (for locked-collateral classes that should exclude), `token_lp_circulating` (LP-locked but analytically circulating), `token_cex_custody_circulating` (CEX custodial, circulating).
   - **Naming convention**: `*_held` / `*_lock` / `*_mint` suffixes signal **excluded** semantics; `*_circulating` suffix signals **NOT excluded**. Self-documenting at read time — a reviewer scanning the crosswalk can immediately gauge whether a row's `relationship_type` is exclusion-flavored or analytics-flavored.

4. **Derivation — Option B two-filter anti-join (ratified iteration #4)**: each supply flavor declares TWO IN-lists. Both filters must match for the anti-join to fire. The dim acts as a validation surface for the crosswalk (defense-in-depth).

   ```sql
   NOT EXISTS (
     SELECT 1
     FROM gold_protocol_contracts_token_relationships pctr
     JOIN gold_protocol_contracts pc
       ON pc.chain = pctr.chain AND pc.contract_address = pctr.contract_address
     WHERE pctr.contract_address = balance.address
       AND pctr.linked_token_address = balance.contract_address
       AND pc.contract_type      IN (<flavor's contract_type list>)
       AND pctr.relationship_type IN (<flavor's relationship_type list>)
   )
   ```

   v1 flavors and their two-list pairs:
   - `_all` (raw): both lists empty — anti-join short-circuits, no exclusions
   - `_scrubbed` (strict-match-legacy):
     - `contract_type` IN-list: `('treasury', 'bridge', 'pegkeeper', 'premint', 'psm', 'wrapper')`
     - `relationship_type` IN-list: `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')`
   - hypothetical `_minimal`: `contract_type` = `('treasury','pegkeeper','premint')`; `relationship_type` = `('token_issuer_held')`
   - hypothetical `_strict`: same `contract_type` as `_scrubbed`; `relationship_type` adds `'token_collateral_circulating'`

5. **MakerDAO USDC PSM** (the load-bearing case under two-filter): dim row `contract_type='pegkeeper'` + crosswalk row `relationship_type='token_collateral_circulating'`. Under `_scrubbed`: `contract_type` filter matches ✓ but `relationship_type` filter mismatches ✗ → no exclusion → USDC at PSM stays circulating ✓. Sky DssLitePsm holding DAI is the same `contract_type='pegkeeper'` shape but crosswalk row is `relationship_type='token_issuer_held'` → BOTH filters match → excluded ✓. Same address-level descriptive label, different per-pair relationship → different flavor decisions.

6. **`pegkeeper` STAYS as a valid `contract_type` value** (iteration #4 reversal of the iteration #2/#3 retirement plan). It's a legitimate descriptive label for what the on-chain contract IS, distinct from the per-pair `relationship_type` semantic on the crosswalk. The retirement-cleanup step in Phase 4 is DROPPED.

7. **Wide-cube impact**: minimal at the cube layer. Per-flavor derivation logic gains TWO macro-resolved IN-lists as parameters (one per filter dimension). One pair of macros per flavor (`scrubbed_exclusion_contract_types()` + `scrubbed_exclusion_relationship_types()`).

8. **Rollout**: 5 phases. This doc is Phase 1 (design ratify). Backfill effort is non-trivial (every existing `parent_contract_address` row → crosswalk row mapped via `contract_type` → `relationship_type` mapping; bridges get multi-token entries via the crosswalk; MakerDAO USDC PSM gets `'token_collateral_circulating'` for analytics provenance) but enables a previously impossible class of corrections + future flavor extensions. Phase 1 ALSO ships `vw_protocol_contracts_token_relationships_enriched` (analyst-facing pre-joined view, per Joanna review).

## §1. Problem statement

### §1.A — Single-parent abuse

The current `gold_protocol_contracts.parent_contract_address` column is a single VARCHAR. Each row represents one (chain, contract_address) AND one parent linkage. For addresses with N parent linkages (e.g., a bridge holding N stablecoins):

- **Option A — duplicate the address under N rows.** Today's implementation. Each row gets a different `artemis_protocol_contract_id` (the surrogate key is composite or version-suffixed). Address-uniqueness invariant on the dim is BROKEN at the natural-key level even if the surrogate key stays unique. Downstream queries that GROUP BY address get the wrong cardinality.
- **Option B — emit only ONE parent and drop the others.** Today's other workaround. The dim row carries a single parent; the un-represented linkages are simply absent. `reserve_balance_zeroing`-style exclusions on those un-represented tokens silently leak through (the bridge's USDT balance contributes to USDT supply because the bridge isn't linked to USDT in the dim).

Empirical example: the **DAI Polygon bridge** holds DAI plus several other stablecoins. The current dim has the bridge linked to only one parent (whichever was seeded first); the un-linked stablecoins' supply over-counts the bridge's holdings as circulating.

### §1.B — Type-filter + parent-JOIN derivation is fragile

The current `is_circulating_for_this_token` flag derivation (inside `vw_evm_address_balances_enriched` or similar) requires:

1. A LEFT JOIN to `gold_protocol_contracts` on `(chain, address)` to fetch `contract_type` + `parent_contract_address`.
2. A CASE-WHEN comparing `contract_type IN ('treasury', 'bridge', 'pegkeeper', 'premint')` AND `parent_contract_address = balance.contract_address` (i.e., the dim row's parent matches the token whose balance we're flagging).

This pattern is:
- **Single-parent-bound**: relies on the parent column carrying exactly one linkage. Multi-token bridges break it.
- **Type+linkage entangled**: the CASE-WHEN conflates "is this address a `reserve_address_exclusion` type" with "is this address linked to THIS token." Two distinct concerns merged into one branch; harder to reason about + extend.

### §1.C — Future filter additions are painful

If we want to extend `reserve_address_exclusion` (e.g., add `restricted` or `lock_box` contract_types) OR add a new linkage concept (e.g., "this CEX address holds X stablecoin" for `_cex_held`-flavor exclusions), each addition requires editing both the dim seed AND the CASE-WHEN. Crosswalk-based design lets us add new linkages (or new types) without touching the derivation SQL.

## §2. Target schema

### §2.A — The crosswalk: relationships as control knob for flavored calculations

**Ratified framing (Chris):** *"Define these relationships but categorize them differently to control calculations."* The crosswalk records ALL known `(address, token)` relationships. The `relationship_type` column categorizes them. Different supply flavors apply different inclusion/exclusion rules based on which `relationship_type` values they treat as exclusion-relevant. Same crosswalk row can be exclusion-relevant for one flavor and informational-only for another.

Key shift from prior iterations: the crosswalk row's PRESENCE no longer means "exclude" by itself — it means "we know about this relationship." The flavor's `relationship_type` IN-list decides whether each row participates in that flavor's exclusion.

#### Directionality of `relationship_type` (uniform schema, type-dependent read)

The two crosswalk columns — `contract_address` and `linked_token_address` — are uniform across all rows, but READ directionality flips based on `relationship_type`. This matters for human-readable docs + governance when adding new types:

| `relationship_type` | Read direction | Plain-English reading | Circulation-status |
|---|---|---|---|
| `token_issuer_held` | `linked_token_address` (token-side) → held-by → `contract_address` (address-side) | "USDC IS ISSUER-HELD at this Circle Reserve address" — the TOKEN'S issuer holds inventory at the address. | Excluded (`_held` suffix) |
| `token_bridge_lock` | `contract_address` (address-side) → holds-bridge-locked → `linked_token_address` (token-side) | "Polygon Matic Bridge HOLDS bridge-locked USDT" — the address is the lock location for the token. | Excluded (`_lock` suffix) |
| `token_wrap_mint` | `contract_address` → wraps/mints → `linked_token_address` | "wstETH wrapper contract WRAPS stETH" — the address is the wrap-mint authority for the token. | Excluded (`_mint` suffix) |
| `token_collateral_circulating` | `contract_address` → holds-as-collateral → `linked_token_address` | "MakerDAO USDC PSM HOLDS USDC as collateral (for DAI)" — the address is a third-party collateral holder. | Circulating (`_circulating` suffix) |

**Schema stays uniform — two columns, one `relationship_type`. Lookup SQL is identical regardless of type:**

```sql
WHERE pctr.contract_address = balance.address
  AND pctr.linked_token_address = balance.contract_address
```

The reading direction is metadata about how a HUMAN interprets the row, not how the SQL JOIN/anti-join operates. Governance rule for adding new `relationship_type` values: document the read direction in the relationship-type-vocabulary table (§2.A.iii below) and update §4.E (directionality validation) accordingly.

#### §2.A.i — `gold_protocol_contracts` — address-level metadata

One row per (chain, contract_address) per SCD2 version. Carries address-level facts. **No exclusion-decision responsibility — `contract_type` is purely descriptive.**

| Column | Description |
|---|---|
| `artemis_protocol_contract_id` | Immutable surrogate key (chain × address-scoped) |
| `chain`, `contract_address` | Natural key |
| `contract_type` | Descriptive classification — `'treasury'`, `'bridge'`, `'pegkeeper'`, `'premint'`, `'psm'`, `'wrapper'`, `'token'`, `'pool'`, `'router'`, `'vault'`, etc. **Address-level property**: what kind of contract is this on-chain. Address appearing in `protocol_contracts` does NOT by itself imply exclusion; the crosswalk's per-pair `relationship_type` carries the exclusion signal. Under the iteration #4 two-filter derivation (§4.B), `contract_type` IS one of two filter dimensions checked at anti-join time — defense-in-depth alongside `relationship_type`. **Note**: `'pegkeeper'` stays as a valid `contract_type` value (it's a descriptive label for what the on-chain contract IS, distinct from any pegkeeper semantic on the crosswalk). MakerDAO USDC PSM gets `contract_type='pegkeeper'` AND crosswalk row `relationship_type='token_collateral_circulating'` for USDC — both filters together correctly identify USDC at PSM as circulating under `_scrubbed` (contract_type matches but relationship_type doesn't). |
| `contract_subtype` | Level 2 classification (e.g., `erc20`, `aave_v3`, `morpho_blue`) |
| `protocol_identifier`, `protocol_code`, `protocol_name` | Protocol attribution |
| `asset_class`, `peg_currency`, `token_symbol`, `token_name`, `decimals` | Token attributes (NULL for non-token addresses) |
| `is_active`, `deprecated_date` | Retire-flag |
| `effective_start_ts`, `effective_end_ts`, `is_current` | SCD2 boundaries |
| `source_identifier`, `source_system`, `notes` | Provenance |

**Retired column**: `parent_contract_address` — moves to the crosswalk as `relationship_type='token_issuer_held'` rows. Hard-deprecates in Phase 5.

**Invariant**: at most one row per `(chain, contract_address, is_current=TRUE)`. Address-uniqueness — enforceable via `dbt_utils.unique_combination_of_columns`.

#### §2.A.ii — `gold_protocol_contracts_token_relationships` — the crosswalk

One row per `(chain, contract_address, linked_chain, linked_token_address)` pair captures ANY known relationship — exclusion-relevant or not.

| Column | Type / nullability | Description |
|---|---|---|
| `chain` | VARCHAR, NOT NULL | The address's home chain |
| `contract_address` | VARCHAR, NOT NULL | The protocol-contract address — FK to `protocol_contracts.(chain, contract_address)`. Agent or subject depending on `relationship_type` (see directionality table above). |
| `linked_chain` | VARCHAR, NOT NULL | The token's chain (often `= chain` for same-chain relationships; differs for cross-chain bridges — see §2.D). Same-chain default — see §7.1 schema lock. |
| `linked_token_address` | VARCHAR, NOT NULL | The token contract. Agent or subject depending on `relationship_type` (see directionality table above). |
| **`relationship_type`** | VARCHAR, NOT NULL | Extensible enum categorizing the relationship. v1 set: `'token_issuer_held'`, `'token_bridge_lock'`, `'token_wrap_mint'`, `'token_collateral_circulating'`. Drives per-flavor exclusion via the flavor's `relationship_type` IN-list. |
| `source_identifier` | VARCHAR, NOT NULL | Provenance (e.g., `'circle_attestation_2024Q3'`, `'manual_seed'`, `'on_chain_event'`, `'migrated_from_parent_column'`) |
| **`active_from`** | DATE, **NOT NULL DEFAULT '1970-01-01'** | Time-bound validity start. **NOT NULL is load-bearing** — `active_from` is part of the composite natural key (§2.A.ii natural-key note); under ANSI SQL, NULL values defeat `UNIQUE` constraints, so NULL would break the uniqueness invariant on `(chain, contract_address, linked_chain, linked_token_address, relationship_type, active_from)`. Enforced via **Option C belt-and-suspenders** (Chris ratify, iteration #5): (1) column-level `NOT NULL` constraint at the bronze/silver/gold table DDL + (2) dbt `not_null` test in schema.yml. **Canonical default**: `'1970-01-01'` (epoch sentinel) — applies uniformly to backfill rows AND live-additions that lack a genuine effective-start timestamp; keeps the seed file uniform. |
| `active_to` | DATE, NULL | Time-bound validity end. NULL = currently active (the common case). Non-NULL only when the relationship has rotated (e.g., bridge V1 → V2 upgrade). NULL permitted on `active_to` because the composite key uses `active_from` only; `active_to` is not part of the natural key. |
| `notes` | VARCHAR, NULL | Free-text justification. NULL permitted. |

#### §2.A.iii — `relationship_type` vocabulary (v1, extensible) — uniform `token_*` naming + circulation-status suffix

The vocabulary follows a strict convention: every value is prefixed `token_*` and suffixed with a **circulation-status indicator** (`_held` / `_lock` / `_mint` = excluded; `_circulating` = NOT excluded). Self-documenting at read time.

| Value | Directionality | Semantic | Circulation-status (suffix-encoded) | In `_scrubbed` exclusion-set? |
|---|---|---|---|---|
| `token_issuer_held` | token → held-by → address | Token's issuer/protocol holds this address (treasuries, reserves, premint vaults, pegkeepers, lockboxes). Covers ALL the legacy `reserve_address_exclusion` "issuer-controlled" semantics. | Excluded (`_held`) | **Yes** |
| `token_bridge_lock` | address → holds-bridge-locked → token | Token is bridge-locked at this address (cross-chain bridge custody, L2 canonical bridge custody, CCTP-style transmitter lockup). | Excluded (`_lock`) | **Yes** |
| `token_wrap_mint` | address → wraps/mints → token | Token is wrapped/minted via this address (wstETH wrap of stETH, wrapped-stablecoin per-chain mint contracts). | Excluded (`_mint`) | **Yes** |
| `token_collateral_circulating` | address → holds-as-collateral → token | Token is held as collateral for another protocol's logic (USDC at MakerDAO USDC PSM as DAI collateral; USDC at Aave as supplied collateral). Captured for analytics provenance. | Circulating (`_circulating`) | **No** |

**Future-extension placeholders** — vocabulary slots reserved for known categories that v1 doesn't actively populate:

| Value | Directionality | Semantic | Circulation-status | Notes |
|---|---|---|---|---|
| `token_collateral_noncirculating` | address → locks-as-collateral → token | Token locked as collateral with no near-term exit (vs `_circulating` collateral that's actively redeemable). Use sparingly — most collateral is `_circulating`. | Excluded (`_noncirculating`) | Reserved; not used in v1 backfill. |
| `token_lp_circulating` | address → holds-in-LP → token | Token in AMM LP position (e.g., USDC half of Uniswap V3 USDC/ETH pool). Analytically distinct from issuer-controlled supply. | Circulating | Reserved; not used in v1 (LP balances flow through normal circulating-supply counts). |
| `token_cex_custody_circulating` | address → custodies → token | Token in known centralized-exchange custody (Binance, Coinbase, etc. hot/cold wallets). | Circulating | Reserved; could become `_noncirculating` variant if a flavor needs CEX-locked exclusion. |
| `token_staked_for_governance_held` | address → stakes → token | Token staked in a governance lockup; held vs withdrawn distinction TBD. | Likely excluded | Reserved; defer until a flavor needs it. |

Each new value MUST be added with: (a) its directionality + plain-English read pattern, (b) its circulation-status suffix (driving the default exclusion-flavor decision), (c) its inclusion in/exclusion from each existing flavor's exclusion-set explicitly enumerated.

**Convention enforcement at PR time**:
- New `_held` / `_lock` / `_mint` / `_noncirculating` suffix MUST default to inclusion in `_scrubbed` exclusion-set unless explicitly argued otherwise
- New `_circulating` suffix MUST default to exclusion from `_scrubbed` exclusion-set unless explicitly argued otherwise
- PR reviewer is free to challenge the default and require a different IN-list decision; the convention is a sane default, not a strict mandate

**No row = no known relationship.** EOAs, third-party wallets that haven't been audited, and generally any address-token pair not landed in the crosswalk: `NOT EXISTS = TRUE` → circulating under every flavor.

**Pegkeeper semantics (iteration #4 update)**:
- The `contract_type='pegkeeper'` value on `protocol_contracts` **STAYS** as a descriptive label (per ratified two-filter design). Pegkeeper IS a kind of on-chain contract — describing what the contract IS at address-level is correct.
- The crosswalk row's `relationship_type` for a pegkeeper address depends on the (address, token) pair: typically `'token_issuer_held'` (issuer-controlled pre-distribution per Tether precedent). NO `relationship_type='pegkeeper'` value in the v1 vocabulary — the crosswalk encodes the PER-PAIR relationship semantic, not the address-level type label.

**Composite natural key**: `(chain, contract_address, linked_chain, linked_token_address, relationship_type, active_from)`. `relationship_type` is part of the key because a given address-token pair COULD theoretically carry multiple distinct relationships (e.g., a contract that's both `'token_issuer_held'` for a token AND `'token_bridge_lock'` for the same token — rare but schematically permitted; flag for explicit analyst review on entry).

**Many-to-many cardinality**:
- One address → many tokens: N crosswalk rows (multi-token bridge = N `token_bridge_lock` rows; multi-asset treasury = N `token_issuer_held` rows)
- One token → many addresses: N crosswalk rows (multiple treasuries = N `token_issuer_held` rows; multiple wrappers = N `token_wrap_mint` rows)
- Same address-token pair across time: N rows differentiated by `active_from`
- Same address-token pair with multiple `relationship_type` values: schematically permitted; analyst-curated

#### Time-bound validity vs `protocol_contracts` SCD2 — two distinct boundary mechanisms

The crosswalk's `active_from` / `active_to` columns are **NOT** the same boundary mechanism as `protocol_contracts.is_current` / `effective_start_ts` / `effective_end_ts` (the dim's SCD2 retire-flag pattern). They serve different purposes:

| Column | Lives on | Semantic | When it changes |
|---|---|---|---|
| `protocol_contracts.is_current` + `effective_start_ts` / `effective_end_ts` | dim | SCD2 versioning of **address-level metadata**. A new version row fires when `contract_type`, `protocol_code`, or any descriptive attribute changes for the same `(chain, contract_address)`. | Address re-labeled (e.g., `'unknown'` → `'treasury'` as new evidence surfaces). Cosmetic or descriptive shifts. |
| `gold_protocol_contracts_token_relationships.active_from` / `active_to` | crosswalk | **Time-bound validity** of an `(address, token, relationship_type)` triple. A row's `active_to` gets set when the relationship physically ends (e.g., bridge contract `V1` retires and `V2` takes over the lock-custody role for the same token). | Real-world relationship change. NOT descriptive metadata churn. |

**Design choice (Phase 1 lock)**: the crosswalk uses `active_from`/`active_to` ONLY — **no `is_current` + SCD2 windowing on the crosswalk itself**. Keeps the crosswalk thin (no per-row versioning overhead) and avoids the two-boundary-conflation pitfall (consumers having to decide whether to filter by `is_current` or `active_to IS NULL`). Consumers always reach for `active_to IS NULL OR active_to > <snapshot_date>` to get the currently-active set.

The derivation (§4.B) JOINs the dim's `is_current = TRUE` snapshot AND filters the crosswalk by `active_from/to` independently — both boundaries enforced at the right layer.

### §2.B — Worked example: Polygon PoS bridge (multi-token, EVM)

A bridge address `0xBRIDGE` on Ethereum holding DAI + USDC + USDT custody for Polygon PoS deposits.

**Today** (single-parent-bound):
- `protocol_contracts` row 1: `(ethereum, 0xBRIDGE, contract_type='bridge', parent=DAI)`
- Either DAI is the only linked token (USDC + USDT leak through as circulating), or duplicate `..., parent=USDC` and `..., parent=USDT` rows that break address-uniqueness.

**Target** (crosswalk with `relationship_type='token_bridge_lock'`):
- `protocol_contracts` row: `(ethereum, 0xBRIDGE, contract_type='bridge', ...)`. ONE row, address-uniqueness preserved. `contract_type` is descriptive metadata (we know this on-chain contract is a bridge); does NOT drive exclusion.
- `protocol_contracts_token_relationships` rows (`relationship_type='token_bridge_lock'` on each — address→holds-bridge-locked→token directionality):
  - `(ethereum, 0xBRIDGE, ethereum, DAI_contract, relationship_type='token_bridge_lock')` — reads "Polygon Bridge holds bridge-locked DAI"
  - `(ethereum, 0xBRIDGE, ethereum, USDC_contract, relationship_type='token_bridge_lock')` — reads "Polygon Bridge holds bridge-locked USDC"
  - `(ethereum, 0xBRIDGE, ethereum, USDT_contract, relationship_type='token_bridge_lock')` — reads "Polygon Bridge holds bridge-locked USDT"

`_scrubbed` flavor's exclusion-set is `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')` → `token_bridge_lock` IS in the set → all three rows match the anti-join → bridge is non-circulating for DAI + USDC + USDT under `_scrubbed`. Multi-token bridge correctly handled with no address-uniqueness compromise.

### §2.C — Worked example: Circle treasury vs MakerDAO PSM (load-bearing distinction under two-filter derivation)

Three addresses, all related to USDC or DAI on Ethereum. The iteration #4 two-filter derivation (§4.B) requires BOTH `contract_type` AND `relationship_type` to match the flavor's IN-lists for exclusion. The combined filter shapes the per-pair exclusion decision.

**Circle Reserve at USDC** — Circle is USDC's issuer:
- `protocol_contracts` row: `(ethereum, 0xCIRCLE_TREASURY, contract_type='treasury', protocol_code='circle', ...)`
- `protocol_contracts_token_relationships` row: `(ethereum, 0xCIRCLE_TREASURY, ethereum, USDC_contract, relationship_type='token_issuer_held')` — reads "USDC IS ISSUER-HELD at Circle Reserve"
- Under `_scrubbed` two-filter: `contract_type='treasury'` ∈ `_scrubbed.contract_type_filter` ✓ AND `relationship_type='token_issuer_held'` ∈ `_scrubbed.relationship_type_filter` ✓ → BOTH match → excluded ✓

**Sky DssLitePsm holding DAI** — Sky/MakerDAO IS DAI's issuer; Sky uses a pegkeeper-style contract:
- `protocol_contracts` row: `(ethereum, 0xSKY_PSM, contract_type='pegkeeper', protocol_code='makerdao', ...)` — pegkeeper IS a valid descriptive `contract_type` label for what this contract IS on-chain (per iteration #4: pegkeeper stays as valid value)
- `protocol_contracts_token_relationships` row: `(ethereum, 0xSKY_PSM, ethereum, DAI_contract, relationship_type='token_issuer_held')` — reads "DAI IS ISSUER-HELD at Sky DssLitePsm"
- Under `_scrubbed` two-filter: `contract_type='pegkeeper'` ∈ `_scrubbed.contract_type_filter` ✓ AND `relationship_type='token_issuer_held'` ∈ `_scrubbed.relationship_type_filter` ✓ → BOTH match → DAI excluded ✓

**MakerDAO USDC PSM** — MakerDAO is NOT USDC's issuer; PSM holds USDC as collateral for DAI. **This is the load-bearing case where the two-filter design protects against false positives**:

> **Status note (2026-05-19, Chris ratify tg 5100):** the MakerDAO USDC PSM address `0x37305b1cd40574e4c5ce33f8e8306be057fd7341` stays `is_current=TRUE` intentionally. The row was re-added to `protocol_contracts_seed.csv` under `contract_type='peg_stability_mechanism'` + `contract_subtype='maker_usdc_psm'` in the Phase 2 operator-step PR, and the per-pair USDC semantic is captured on the crosswalk as `token_collateral_circulating` (NOT `token_issuer_held`). The earlier "stale row — handle via Phase 3 fix-forward" framing was a misread; the row is canonical, not stale.

- `protocol_contracts` row: `(ethereum, 0xMAKER_PSM, contract_type='pegkeeper', protocol_code='makerdao', ...)` — same `contract_type` as Sky DssLitePsm (both are pegkeeper-style contracts)
- `protocol_contracts_token_relationships` rows (two — one per token):
  - `(ethereum, 0xMAKER_PSM, ethereum, DAI_contract, relationship_type='token_issuer_held')` — reads "DAI IS ISSUER-HELD at MakerDAO PSM" (MakerDAO IS DAI's issuer). MOOT in practice — the PSM holds USDC, not DAI — but schematically permitted.
  - `(ethereum, 0xMAKER_PSM, ethereum, USDC_contract, relationship_type='token_collateral_circulating')` — reads "MakerDAO USDC PSM HOLDS USDC as collateral (for DAI)." MakerDAO is NOT USDC's issuer; USDC at the PSM is third-party-protocol collateral, analytically circulating.
- Under `_scrubbed` two-filter for the (PSM, USDC) balance row:
  - `contract_type='pegkeeper'` ∈ `_scrubbed.contract_type_filter` ✓ (matches)
  - `relationship_type='token_collateral_circulating'` ∈ `_scrubbed.relationship_type_filter` ✗ (does NOT match — `_circulating` suffix signals analytics-only)
  - `NOT EXISTS` = TRUE → USDC at MakerDAO PSM stays circulating ✓
- Under a hypothetical `_strict` flavor that includes `'token_collateral_circulating'` in its `relationship_type_filter`: BOTH filters match → USDC at PSM would be excluded. Same crosswalk row, different flavor decision.

**Why two-filter beats single-filter (defense-in-depth)**:
- Imagine a malformed crosswalk row: `(0xRANDOM_EOA, USDC, relationship_type='token_issuer_held')` mistakenly added by a bad-faith or buggy seed PR. Under single-filter (relationship_type-only), this would silently exclude USDC at the random EOA. Under two-filter, the `contract_type` lookup MUST also match a known-Fork-C5 type on `protocol_contracts` — random EOAs don't appear in `protocol_contracts` at all, so the JOIN returns no row → no exclusion. The dim functions as a validation surface.
- Imagine an analyst accidentally tags MakerDAO USDC PSM as `relationship_type='token_issuer_held'` (the iteration #2/#3 bug we'd want to catch). Under two-filter with `contract_type='pegkeeper'` ∈ filter list, this WOULD still exclude — same as single-filter. The two-filter design doesn't auto-correct *misclassified* `relationship_type` values; it catches *unfounded* exclusion claims where no `protocol_contracts` row backs the address.

**Net design property**: same address (and even same address-token pair) CAN have different exclusion semantics under different flavors. Recording the relationship in the crosswalk is decoupled from deciding whether that relationship is exclusion-relevant. The PAIR (`contract_type`, `relationship_type`) IS the control knob; the flavor's PAIR of IN-lists IS the decision authority.

This is the "categorize differently to control calculations" ratified framing made concrete with defense-in-depth.

### §2.D — Worked example: Wormhole TokenBridge (cross-chain)

Wormhole TokenBridge program holds canonical USDC on Ethereum that backs wormhole-wrapped USDC on destination chains.

**`protocol_contracts` row**:
- `(ethereum, <wormhole_bridge_contract>, contract_type='bridge', protocol_code='wormhole', ...)`

**`protocol_contracts_token_relationships` row** (same-chain bridge lock):
- `(ethereum, <wormhole_bridge_contract>, ethereum, USDC_eth_contract, relationship_type='token_bridge_lock')` — reads "Wormhole bridge contract HOLDS bridge-locked USDC"

The wrapped-USDC variant on the destination chain (e.g., Solana) gets its OWN crosswalk row using `relationship_type='token_wrap_mint'`:
- `(solana, <wormhole_wrap_mint_authority>, solana, wormhole_wrapped_USDC_solana_mint, relationship_type='token_wrap_mint')` — reads "Wormhole wrap-mint authority WRAPS wormhole-wrapped USDC"

Both rows ARE exclusion-relevant under `_scrubbed` (which includes both `token_bridge_lock` and `token_wrap_mint` in its exclusion-set). The result: the Ethereum-side locked USDC is excluded from Ethereum's USDC circulating supply, AND the Solana-side wrapped USDC's mint-authority custody is excluded from the wrapped-USDC's circulating supply. Symmetric handling.

For genuinely cross-chain crosswalk rows (where `chain != linked_chain`), the same pattern applies — see §2.E for the multi-VM treatment.

### §2.E — Multi-VM applicability

EVM is the v1 scope, but the schema is intended to extend cleanly to SVM (Solana), MoveVM (Aptos / Sui), NEARVM (NEAR), TVM (TON), XRPL, and future VMs. The key shape and crosswalk semantic generalize as follows.

#### VM-agnostic natural-key shape

The `(chain, contract_address)` natural key is interpretable per VM:

| VM | "contract_address" meaning | Notes |
|---|---|---|
| EVM | smart contract address (20-byte hex, e.g. `0xdAC1...ec7`) | One contract per address |
| SVM | program ID OR token account address — see §2.D SPL note below | Solana shape diverges from EVM; address scope choice matters |
| MoveVM (Aptos, Sui) | module address (the publisher), `address::module::resource` for fine-grain | Modules + struct types; address-grain alone covers the basic case |
| NEARVM (NEAR) | account ID (e.g., `usdt.tether-token.near`) | Account-grain natural; no separate "contract address" concept |
| TVM (TON) | contract address (base64 workchain-prefixed) | Contract-grain |
| XRPL | issuer account address | Issuer-account-grain for token issuance/holdings |

The schema's `contract_address` column is a VARCHAR; per-VM normalization (case, prefix, base) handled upstream in the bronze layer the same way it is today for the existing dim. **No schema column changes for VM-agnosticism** — the column shape works for all VMs via VARCHAR with VM-appropriate content.

#### SVM-specific: program vs token-account grain

Solana SPL tokens have a per-(wallet, mint) **associated token account (ATA)** — one ATA address per token a wallet holds. So the EVM pattern of "one contract address holds many tokens" doesn't map directly:

- **EVM bridge**: one address (`0xBRIDGE`) holds USDC + USDT + DAI directly. One `protocol_contracts` row, three `protocol_contracts_token_relationships` rows.
- **SVM bridge**: one PROGRAM (e.g., Wormhole TokenBridge program) owns N ATAs, each ATA holds one mint. The PROGRAM is the conceptual "bridge"; the ATAs are implementation details.

Two SVM-side modeling choices for the crosswalk:

- **(a) Crosswalk at program-grain**: `contract_address` = bridge program ID. Crosswalk emits one row per `(program, linked_mint)` pair. The program "links" to multiple mints conceptually, even though on-chain it routes through per-mint ATAs. Matches the EVM bridge semantic — one entity, many tokens.
- **(b) Crosswalk at ATA-grain**: `contract_address` = each ATA address. Crosswalk has 1:1 rows. The bridge's multi-token-holding nature is captured by the protocol_contracts entries for each ATA listing the same `protocol_code='wormhole_bridge'` + `contract_type='bridge'`.

**Lean: (a) program-grain** for the analyst-facing semantic (`reserve_balance_zeroing` asks "is this BRIDGE excluded from circulating?" — yes, regardless of which ATA holds which mint). Backstop: ATAs are addresses too; can co-exist as their own `protocol_contracts` entries if downstream consumers need ATA-level granularity. Per-VM ratify pre Phase 4.

#### Cross-chain `linked_token_address`

Bridge addresses commonly affect tokens on a DIFFERENT chain than where the bridge address lives. Examples:

- **Wormhole TokenBridge on Ethereum** mints/burns wrapped USDC on Solana, Avalanche, BSC, etc.
- **CCTP MessageTransmitter on Ethereum** triggers USDC mint/burn on Avalanche / Solana / Polygon / etc.
- **Polygon PoS bridge on Ethereum** holds DAI on Ethereum; minted DAI on Polygon traces back to this address.

The crosswalk must support `linked_token_address` on a different chain than `contract_address`. Schema extension:

```yaml
gold_protocol_contracts_token_relationships:
  chain                       # the bridge/treasury's home chain
  contract_address            # the bridge/treasury address on `chain`
  linked_chain                # the token's chain (often differs from `chain` for cross-chain bridges)
  linked_token_address     # the token contract on `linked_chain`
  source_identifier
  active_from / active_to
  notes
```

**Lean: 4-column natural key** `(chain, contract_address, linked_chain, linked_token_address)` + `active_from` if time-bound. No FK constraint requiring `linked_chain = chain`. Schema is VM-agnostic; cross-chain semantic captured naturally.

For same-chain linkages (the EVM bridge holding stablecoins on the SAME chain), `linked_chain = chain`. Same-chain is the common case; cross-chain is the load-bearing addition.

#### Cross-VM scoping — shared crosswalk vs per-VM crosswalk

Two scoping choices for the crosswalk table:

- **(a) Shared global crosswalk**: one `gold_protocol_contracts_token_relationships` table covering ALL VMs. Cross-VM bridge linkages naturally fit (one row per cross-chain linkage regardless of VM crossover).
- **(b) Per-VM crosswalk**: `gold_evm_protocol_contracts_token_relationships`, `gold_svm_*`, etc. Mirrors the existing dim-sharding pattern where some VM dims live in per-VM schemas.

**Lean: (a) shared global crosswalk** for v1. The crosswalk is a thin two-column linkage table (no per-VM semantics beyond what `chain` already encodes); sharing keeps cross-VM bridge representation in one place. Schema scoping (`GOLD.PROTOCOLS_METADATA.protocol_contracts_token_relationships`) mirrors the existing `gold_protocol_contracts` placement, not the per-chain `GOLD.<CHAIN>.<fact>` pattern.

If per-VM dim sharding ever lands for `protocol_contracts` itself, the crosswalk can shard symmetrically without changing semantics. Open question §8.9 below; revisit at Phase 2 schema lock.

## §3. Migration from current to target

### §3.A — Per-row transformation (existing `parent_contract_address` → `relationship_type='token_issuer_held'` crosswalk row)

Existing `parent_contract_address` rows represent the legacy single-parent linkage. Under iteration #3, every such row maps to a crosswalk row with `relationship_type='token_issuer_held'` because the legacy semantic was always "issuer owns this address for this token" (treasury, premint, pegkeeper — all issuer-controlled inventory) OR "this is a bridge for this token" (which becomes `'token_bridge_lock'`).

Mapping table from existing `protocol_contracts.contract_type` to new crosswalk `relationship_type` during backfill (audit required — see Phase 2 in §7):

| Existing `protocol_contracts.contract_type` | New `relationship_type` | Reasoning |
|---|---|---|
| `'treasury'` | `'token_issuer_held'` | Issuer-controlled treasury inventory |
| `'premint'` | `'token_issuer_held'` | Issuer-controlled pre-distribution mint |
| `'pegkeeper'` | `'token_issuer_held'` | Tether-precedent: pegkeeper = issuer-controlled pre-distribution |
| `'bridge'` | `'token_bridge_lock'` | Bridge custody (cross-chain or L2 canonical) |
| any other (non-Fork-C5) with non-NULL `parent_contract_address` | **SKIP** — analyst audit | Likely incidental metadata, not exclusion-intent. Verify before migrating. |

```sql
INSERT INTO protocol_contracts_token_relationships
  (chain, contract_address, linked_chain, linked_token_address,
   relationship_type, source_identifier, active_from, active_to, notes)
SELECT
  pc.chain,
  pc.contract_address,
  pc.chain,                                    -- same-chain default
  pc.parent_contract_address,
  CASE pc.contract_type
    WHEN 'treasury'  THEN 'token_issuer_held'
    WHEN 'premint'   THEN 'token_issuer_held'
    WHEN 'pegkeeper' THEN 'token_issuer_held'
    WHEN 'bridge'    THEN 'token_bridge_lock'
  END AS relationship_type,
  'migrated_from_parent_column' AS source_identifier,
  pc.effective_start_ts AS active_from,
  NULL AS active_to,
  CONCAT('Migrated from parent_contract_address; legacy contract_type=', pc.contract_type) AS notes
FROM gold_protocol_contracts pc
WHERE pc.parent_contract_address IS NOT NULL
  AND pc.contract_type IN ('treasury','premint','pegkeeper','bridge')
  AND pc.is_current = TRUE;
```

For rows with NULL `parent_contract_address`: no crosswalk row (address has no recorded token relationship).

### §3.B — Multi-parent backfill (cases the legacy schema couldn't express)

Cases where the address SHOULD have multiple crosswalk rows but currently has only one (multi-token bridges, multi-asset treasuries): **manual backfill required.** Source the additional linkages from:

- Existing `fact_<chain>_stablecoin_bridge_addresses` + `_premint_addresses` legacy tables — these have richer linkages than the seed today.
- On-chain audits for known multi-asset addresses (Ethena, Maker, Circle, Tether treasury sets).
- Bridge protocol documentation (Wormhole, CCTP, LayerZero OFT registries).

Backfill ownership: starts with the analyst surface (Joanna + Bolton); each row in the backfill needs a `source_identifier` documenting provenance + a `relationship_type` chosen from the v1 vocabulary.

### §3.C — Address-uniqueness reconciliation

Where the current dim has DUPLICATE address rows due to single-parent abuse (`(polygon, 0xBRIDGE, parent=DAI)` and `(polygon, 0xBRIDGE, parent=USDC)`):

1. **Collapse** to one `protocol_contracts` row per (chain, address). Pick the canonical `protocol_code` + `contract_type` (descriptive) + provenance.
2. **Emit** N crosswalk rows — one per previously-distinct parent linkage, each with `relationship_type='token_bridge_lock'` (for bridges) or `'token_issuer_held'` (for treasuries/premint).
3. **Verify**: post-migration, `dbt_utils.unique_combination_of_columns` on `(chain, contract_address)` for current-version rows should pass.

### §3.D — Backwards-compat during transition

The `parent_contract_address` column on `gold_protocol_contracts` remains during the transition phase. Implementation choices:

- **Option (a) — View-resolved LISTAGG**: `gold_protocol_contracts` becomes a view that LEFT JOINs the crosswalk filtered to `relationship_type='token_issuer_held'` and computes `parent_contract_address = LISTAGG(linked_token_address)`. Multi-parent rows show comma-separated values — visible shape change.
- **Option (b) — `__deprecated` suffix rename** (per Joanna review): rename the column to `parent_contract_address__deprecated` during the transition window. Any consumer query referencing the old name BREAKS LOUDLY with a SQL error.
- **Option (c) — Scalar + multi-parent flag**: `parent_contract_address` = `LISTAGG[0]` (lexicographic first), `parent_contract_address_is_multi` = boolean flag.
- **Option (d) — Frozen at migration**: keep the column on the materialized dim, snapshot at migration time.

**Lean (iteration #4, per Joanna): (b) `__deprecated` rename** — silent-wrong > loud-broken; the explicit `__deprecated` suffix self-documents the deprecation state and forces consumer migration via SQL failures. Open question §8 Q20.

The column **fully retires** in Phase 5 (see §7).

### §3.E — Capturing third-party collateral rows (NEW under iteration #3)

The legacy schema could NOT represent "MakerDAO PSM holds USDC as collateral" — there was no `relationship_type='token_collateral_circulating'` slot. Under iteration #3 these rows CAN now be captured. Initial third-party collateral backfill candidates (analyst-curated, low priority for v1 since `_scrubbed` doesn't exclude them):

- MakerDAO USDC PSM, USDP PSM, GUSD PSM — `relationship_type='token_collateral_circulating'`
- Aave / Compound major-collateral positions (if analytically useful to record)
- Other PSM-style architectures across the stablecoin universe

These rows are captured for analytics provenance + future flavor extensions; NOT required for `_scrubbed` parity with legacy. Defer to Phase 4 as iterative add.

## §4. Flavor-parameterized derivation — anti-join with per-flavor `relationship_type` filter

### §4.A — Current derivation (today)

In `vw_evm_address_balances_enriched` (or analog), the flag is computed via:

```sql
LEFT JOIN gold_protocol_contracts pc
  ON pc.chain = balance.chain
 AND pc.contract_address = balance.address
 AND pc.is_current = TRUE

-- in the SELECT:
CASE
  WHEN pc.contract_type IN ('treasury','bridge','pegkeeper','premint')
   AND pc.parent_contract_address = balance.contract_address
  THEN FALSE
  ELSE TRUE
END AS is_circulating_for_this_token
```

Two concerns conflated: (a) is this address a `reserve_address_exclusion` type, AND (b) does its parent match this token. Single-parent constraint hard-coded. Single-valued `is_circulating_for_this_token` flag with NO per-flavor flexibility.

### §4.B — Target derivation: per-flavor anti-join against the crosswalk

Each supply flavor declares TWO IN-lists — one for `protocol_contracts.contract_type` (address-level descriptive label) and one for `protocol_contracts_token_relationships.relationship_type` (per-pair relationship semantic). Both filters must match for exclusion. Defense-in-depth — the dim acts as a validation surface for the crosswalk.

```sql
SELECT
  balance.*,
  NOT EXISTS (
    SELECT 1
    FROM gold_protocol_contracts_token_relationships pctr
    JOIN gold_protocol_contracts pc
      ON pc.chain = pctr.chain                         -- load-bearing chain match on dim JOIN
     AND pc.contract_address = pctr.contract_address
     AND pc.is_current = TRUE
    WHERE pctr.chain = balance.chain                   -- load-bearing chain match on outer filter
      AND pctr.contract_address = balance.address
      AND pctr.linked_chain = balance.chain            -- same-chain default; cross-chain handled separately
      AND pctr.linked_token_address = balance.contract_address
      AND pc.contract_type IN (<flavor's contract_type list>)
      AND pctr.relationship_type IN (<flavor's relationship_type list>)
      AND (pctr.active_to IS NULL OR pctr.active_to > balance.block_date)
      AND pctr.active_from <= balance.block_date
  ) AS is_circulating_for_this_token__<flavor>
FROM <balance_source> balance
```

**Load-bearing chain filter** (`pctr.chain = balance.chain` AND `pc.chain = pctr.chain`): deterministic-deployment bridges and tokens share hex addresses across multiple chains. Without the chain filter on BOTH the dim JOIN and the crosswalk outer filter, an exclusion crosswalk row on one chain (e.g., Polygon Matic Bridge `0x40ec5b33f54e0e8a33a975908c5ba1c14e5bbbdf` on Ethereum holding DAI) would silently match balance rows for the SAME hex address on a different chain (e.g., a separate-protocol contract that happens to share `0x40ec5b33f...` on Optimism). That is THIS DESIGN'S PRIMARY USE CASE failing silently. Worked example in §4.E.

The chain filter appears in two places (dim JOIN + crosswalk outer WHERE) — both are required:
- `pc.chain = pctr.chain` on the JOIN prevents the dim row of one chain from authorizing a crosswalk row of another chain.
- `pctr.chain = balance.chain` on the outer WHERE prevents a crosswalk row of one chain from firing against a balance row of another chain.

Both filter lists are supplied at derivation time. v1 flavors and their two-list pairs:

| Flavor | `contract_type` IN-list | `relationship_type` IN-list | Semantic |
|---|---|---|---|
| `_all` (raw) | `∅` (empty — anti-join short-circuits) | `∅` | No exclusions. Every balance row is circulating. The honest-flow flavor. |
| `_scrubbed` (strict-match-legacy) | `('treasury', 'bridge', 'pegkeeper', 'premint', 'psm', 'wrapper')` | `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')` | Mirrors legacy `reserve_address_exclusion` umbrella; both filters together require a known-protocol-contract address WITH an exclusion-flavored relationship. |
| `_minimal` (hypothetical, not v1) | `('treasury', 'pegkeeper', 'premint')` | `('token_issuer_held')` | Issuer-controlled supply ONLY. Bridges and wrappers stay circulating. |
| `_strict` (hypothetical, not v1) | `('treasury', 'bridge', 'pegkeeper', 'premint', 'psm', 'wrapper')` | `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint', 'token_collateral_circulating')` | Maximum filtering — adds `'token_collateral_circulating'` to relationship_type list (PSM-locked USDC would be excluded). |

Key properties (iteration #4):
- **Two-filter anti-join with `JOIN` to the dim** — both filters must match. The dim acts as a validation surface: a crosswalk row referencing an address with NO `protocol_contracts` entry produces no JOIN match → no exclusion. Defense-in-depth.
- **Per-flavor decoupling**: each flavor independently controls BOTH IN-lists. Adding a new flavor = adding a new derivation column + declaring BOTH lists. No crosswalk-row changes required.
- **Per-pair scoping**: each `(address, token)` pair categorized at TWO levels — address-level `contract_type` AND per-pair `relationship_type`. The flavor's two-list pair decides exclusion-relevance.
- **NULL-safe at the balance row**: ordinary EOAs (no crosswalk row AND no dim row) → `NOT EXISTS = TRUE` for every flavor → `is_circulating = TRUE` under every flavor. Correct semantic.
- **Time-bound** via `active_from` / `active_to` filters on the crosswalk — protocol upgrades / address rotations handled naturally.
- **No fan-out** — anti-joins evaluate per balance row; no duplication risk.
- **Performance**: the JOIN adds one table read per balance row. Both `protocol_contracts` (thousands of rows) and the crosswalk (thousands post-Phase-4) are small, with `(chain, contract_address)` PK alignment supporting predicate pushdown. **Pre-Phase-3 EXPLAIN audit complete (§8 Q11)** — Slydell SHIP AS-IS verdict: anti-join cost < 1% scan overhead, < 0.5s at 2XL incremental, partition pruning on `ADDRESS_BALANCES` survives identically (27/48,446 partitions, +0.07% scan). **Plan shape correction**: Snowflake's `NOT EXISTS` does NOT compile to `HashJoin [ANTI]`; it always compiles to `LeftOuterJoin + 2× Aggregate` (with `SYSTEM$DISTINCT_ID()` `GROUP BY`), regardless of CTE / direct-table / temporal-filter shape. This is the canonical Snowflake `NOT EXISTS` rewrite — a bulk hash join executed in one pass, not a per-row nested loop. Revised pass criterion for §8 Q11: plan shows `LeftOuterJoin` (not `NestedLoop`), `SYSTEM$DISTINCT_ID()` `GROUP BY` present, `ADDRESS_BALANCES` partition count identical to baseline.

### §4.C — Macro-resolution pattern (operationalizing the two-filter flavor parameter)

Each flavor's TWO IN-lists are best encoded as a pair of dbt macros:

```jinja
{%- macro scrubbed_exclusion_contract_types() -%}
    ('treasury', 'bridge', 'pegkeeper', 'premint', 'psm', 'wrapper')
{%- endmacro -%}

{%- macro scrubbed_exclusion_relationship_types() -%}
    ('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')
{%- endmacro -%}

{%- macro all_exclusion_contract_types() -%}
    ()  -- empty; anti-join short-circuits via NOT EXISTS = TRUE
{%- endmacro -%}

{%- macro all_exclusion_relationship_types() -%}
    ()  -- empty
{%- endmacro -%}
```

Consumer usage in `vw_evm_address_balances_enriched`:

```sql
NOT EXISTS (
  SELECT 1 FROM gold_protocol_contracts_token_relationships pctr
  JOIN gold_protocol_contracts pc ON pc.chain = pctr.chain AND pc.contract_address = pctr.contract_address AND pc.is_current = TRUE
  WHERE ...
    AND pc.contract_type IN {{ scrubbed_exclusion_contract_types() }}
    AND pctr.relationship_type IN {{ scrubbed_exclusion_relationship_types() }}
) AS is_circulating_for_this_token__scrubbed
```

OR, equivalently, the flavor's `_filter` macro (paralleling `legacy_all_filter`, `scrubbed_filter` on the comparison side) can take BOTH IN-lists inline as a single composite macro per flavor.

Alternative: per-flavor IN-lists could live as a seed (`metric_flavor_filter_seed.csv` with rows `(flavor, filter_kind, value, is_exclusion_relevant)` where `filter_kind ∈ {'contract_type', 'relationship_type'}`) rather than as in-code macros, surfacing the configuration to analyst review without a code change. Open question — see §8 Q15.

### §4.D — Materialization consideration

The anti-join evaluates against a small crosswalk table (thousands of rows at most post-backfill). Snowflake's predicate pushdown on `(chain, contract_address)` makes per-row evaluation cheap. Materialization is optional.

Lean: **evaluate at the labeled-view layer** (`vw_evm_address_balances_enriched` and analogs) where the flag is derived today. Emit ONE column per flavor (`is_circulating_for_this_token__scrubbed`, `is_circulating_for_this_token__all`, etc.) so wide cubes can consume the appropriate flag per flavor column.

If crosswalk grows to hundreds of thousands of rows (new VMs / many flavors), revisit: materialize the per-flavor flag matrix as a `(chain, address, contract_address, is_circulating_scrubbed, is_circulating_minimal, ...)` lookup table refreshed per crosswalk update. Defer to Slydell post-Phase-3 EXPLAIN.

### §4.E — Anti-join correctness notes (with directionality + two-filter)

- **Multi-token bridge case** (`contract_type='bridge'`, `relationship_type='token_bridge_lock'`): Polygon PoS bridge has dim row `(ethereum, 0xBRIDGE, contract_type='bridge')` + 3 crosswalk rows for `(ethereum, 0xBRIDGE, [DAI|USDC|USDT], 'token_bridge_lock')`. For a balance row `(ethereum, 0xBRIDGE, USDC_contract)` under `_scrubbed`: `contract_type='bridge'` ∈ `_scrubbed.contract_type_filter` ✓ AND `relationship_type='token_bridge_lock'` ∈ `_scrubbed.relationship_type_filter` ✓ → BOTH match → `is_circulating = FALSE` ✓.
- **MakerDAO USDC PSM** (`contract_type='pegkeeper'`, `relationship_type='token_collateral_circulating'`): dim row + crosswalk row exist. Under `_scrubbed`: `contract_type='pegkeeper'` ∈ filter ✓ BUT `relationship_type='token_collateral_circulating'` ∈ filter ✗ → second filter FAILS → no match → `is_circulating = TRUE` → USDC at PSM stays circulating ✓. Under a hypothetical `_strict` flavor including `'token_collateral_circulating'` in its relationship_type IN-list, BOTH filters match → excluded. Same row, different flavor decisions.
- **Sky DssLitePsm holding DAI** (`contract_type='pegkeeper'`, `relationship_type='token_issuer_held'`, token→held-by→address directionality): dim row + crosswalk row exist. Under `_scrubbed`: BOTH filters match → DAI at Sky PSM excluded ✓.
- **Circle Reserve at USDC** (`contract_type='treasury'`, `relationship_type='token_issuer_held'`): BOTH filters match → excluded ✓.
- **Address with no crosswalk rows**: ordinary EOA, or a known protocol address whose linkages haven't been backfilled. EXISTS returns 0 under every flavor (JOIN finds nothing OR crosswalk has nothing) → `is_circulating = TRUE` under every flavor. Semantically correct.
- **Defense-in-depth case — orphan crosswalk row** (validation surface): imagine a malformed seed entry `(ethereum, 0xRANDOM_EOA, ethereum, USDC, relationship_type='token_issuer_held')` where `0xRANDOM_EOA` has NO `protocol_contracts` row. The JOIN to `gold_protocol_contracts` returns no row → anti-join fails → balance row at `0xRANDOM_EOA` correctly stays circulating. The two-filter design protects against malformed exclusion claims that lack dim backing.
- **Deterministic-deployment hex collision** (the PRIMARY use case the chain filter protects against): Polygon Matic Bridge address `0x40ec5b33f54e0e8a33a975908c5ba1c14e5bbbdf` exists on Ethereum (where the bridge contract lives, holding DAI on the L1 side). Crosswalk row: `(ethereum, 0x40ec5b33f..., ethereum, DAI_contract, 'token_bridge_lock')`. Consider a deterministic-deployment scenario where the SAME hex `0x40ec5b33f...` exists on Optimism as a completely unrelated contract (e.g., a CREATE2-deployed proxy of a separate protocol) — possible because the hex address is the CREATE2 / nonce-deterministic deployment output, and some bridges intentionally deploy at the same address across chains via tooling like Safe Singleton Factory / 0age's CREATE2 deployer. WITHOUT the chain filter, a balance row `(optimism, 0x40ec5b33f..., USDC_optimism)` would EXISTS-match the Ethereum-side crosswalk row → silently excluded from Optimism USDC supply, a wrong answer. WITH the chain filter (`pctr.chain = balance.chain` AND `pc.chain = pctr.chain`), only Ethereum balance rows can match the Ethereum crosswalk row. Multi-chain bridges (Wormhole TokenBridge, Optimism L1StandardBridge, Arbitrum L1 ERC20 Gateway) commonly trigger this collision pattern; the chain filter is non-negotiable.

### §4.F — Directionality validation

Adding a new `relationship_type` value REQUIRES updating: (a) the directionality table in §2.A (read direction + plain-English reading), (b) the per-flavor exclusion-set membership decision for each existing flavor. The directionality matters because the anti-join SQL is uniform but the human reading isn't — a `relationship_type='token_lp_locked'` row reads "address HOLDS lp-locked token," not "token OWNS address." Document at PR time; reject crosswalk seeds adding rows with undocumented `relationship_type` values.

## §5. Wide-cube impact — per-flavor `relationship_type` filter as a parameter

Per the just-cutover wide-cube architecture (PR #4785), `_scrubbed` columns are computed via CASE-WHEN over the `is_circulating_for_this_token` row flag from `vw_evm_address_balances_enriched`:

```sql
SUM(CASE WHEN is_circulating_for_this_token THEN balance_usd ELSE 0 END) AS supply_scrubbed_usd
```

Under iteration #3 the enriched view emits ONE `is_circulating_for_this_token__<flavor>` column per supply flavor (§4.D). The cube's CASE-WHEN reads the appropriate per-flavor flag:

```sql
SUM(CASE WHEN is_circulating_for_this_token__scrubbed THEN balance_usd ELSE 0 END) AS supply_scrubbed_usd,
-- future flavors emit their own columns:
SUM(CASE WHEN is_circulating_for_this_token__minimal THEN balance_usd ELSE 0 END) AS supply_minimal_usd,
SUM(CASE WHEN is_circulating_for_this_token__strict THEN balance_usd ELSE 0 END) AS supply_strict_usd
```

**Per-cube impact** *(post-#4988 supersession note: supply-side shape changed from `_scrubbed` flavor columns to component-enumeration. The `is_circulating_for_this_token` predicate boolean was replaced by 5 explicit component-membership booleans (`is_bridged`, `is_treasury`, etc.) that drive 5 component column families; circulating is derived at the QH layer via the `circulating_residual` macro. The framing below describes the pre-#4988 supply-cube shape; current shape lives at [`nextgen_architecture/quality_hub_data_structure.md`](nextgen_architecture/quality_hub_data_structure.md) §3.)*:
- `agg_daily_evm_supply_metrics_chain_contract` + `_chain_asset_class` (post-#4988 — renamed from `agg_daily_evm_token_supply` + `_chain`) — historical pre-#4988 design carried `supply_scrubbed_usd`, `supply_scrubbed_native`, `holder_count_scrubbed` columns reading `is_circulating_for_this_token__scrubbed`; current design carries `total_*` + 5 component-family columns (`bridged_*`, `treasury_*`, `premint_*`, `peg_stability_*`, `wrap_mint_*`) driven by per-component EXISTS clauses in the source view.
- `agg_daily_evm_transfer_metrics_chain_contract_transfer_type` + `_chain_asset_class` (renamed from `agg_daily_evm_token_transfer_metrics` + `_chain`) — `_scrubbed` columns continue to inherit the mint/burn exclusion + legacy `_all` thin row filter (per `flavors/scrubbed.md`). Transfer-side flavor pair preserved per Chris rule (d); `reserve_balance_zeroing` (via `is_circulating_for_this_token`) does NOT apply to transfer-grain columns. No change.
- `_raw` columns — unaffected (full-universe; component-enumeration applies to the derived circulating arm only).

**Macro consolidation**: each flavor ships TWO macros (one per filter dimension):
- `scrubbed_exclusion_contract_types()` → `('treasury', 'bridge', 'pegkeeper', 'premint', 'psm', 'wrapper')`
- `scrubbed_exclusion_relationship_types()` → `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')`
- `all_exclusion_contract_types()` / `all_exclusion_relationship_types()` → empty (anti-join short-circuits)
- Future flavors add their own pair.

The macro-resolved filter pair is the SINGLE place to change a flavor's exclusion behavior. Adding `'token_lp_circulating'` to `_scrubbed` is a one-macro-edit operation (on the relationship_type macro) — no derivation rewrite, no crosswalk-row touch, no cube SQL change.

**Net wide-cube SQL impact**: minor — cube reads suffixed `__scrubbed` flag column (column-rename PR at the same time as Phase 3 derivation rewrite). Cube paired-column architecture stays as ratified in PR #4785. Adding flavors becomes a low-cost operation: macro + derivation column + cube column for each new flavor.

### §5.A — Backwards-compat: bare `is_circulating_for_this_token` column

For the transition period, the enriched view emits BOTH `is_circulating_for_this_token` (alias to `__scrubbed` — the legacy default flavor) AND `is_circulating_for_this_token__scrubbed`. Consumers reading the bare column get the `_scrubbed` semantic by default; new consumers should read the suffixed column. The bare-column alias drops in Phase 5 alongside `parent_contract_address` retirement.

## §6. Flavors — paired `(contract_type, relationship_type)` IN-lists as per-flavor control

### §6.A — Flavors as TWO IN-lists (iteration #4)

The core iteration #4 design choice: **a flavor is a PAIR of IN-lists — one for `contract_type`, one for `relationship_type`.** Both filters must match a candidate row at anti-join time for the exclusion to fire (Option B / two-filter / defense-in-depth, ratified by Chris).

The v1 flavor → IN-list-pair mapping (single source of truth):

| Flavor | `contract_type` IN-list | `relationship_type` IN-list | Drift vs legacy |
|---|---|---|---|
| `_all` (raw, naive flow) | `∅` (empty; anti-join short-circuits) | `∅` | Methodologically distinct from legacy `_all`; honest-flow metric. Empirical drift varies by token (e.g., +41% on USDe ETH per `definitions/transfer_volume_all.md`). |
| `_scrubbed` (strict-match-legacy) | `('treasury', 'bridge', 'pegkeeper', 'premint', 'psm', 'wrapper')` | `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')` | Cent-perfect parity with legacy `_all` on ratified contracts. Two-filter requires BOTH a known-protocol-contract address AND an exclusion-flavored relationship; protects against malformed seed entries. |
| `_minimal` (future, not v1) | `('treasury', 'pegkeeper', 'premint')` | `('token_issuer_held')` | Tighter than `_scrubbed` — bridges and wrappers stay circulating. Useful for "issuer-controlled-only" reporting. |
| `_strict` (future, not v1) | `('treasury', 'bridge', 'pegkeeper', 'premint', 'psm', 'wrapper')` | `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint', 'token_collateral_circulating')` | Stricter than `_scrubbed` — adds `'token_collateral_circulating'` to the relationship-side filter; PSM-style collateral holdings WOULD be excluded under `_strict`. |

Each flavor's two IN-lists together form the SINGLE configuration surface. Changing a flavor's behavior = editing its two lists (two co-located macros, one PR). Adding a new flavor = declaring TWO new IN-lists + emitting a per-flavor flag column from the enriched view + adding paired columns to the wide cube.

**Why the two-filter design** (defense-in-depth, ratified):
1. The dim acts as a validation surface. If a malformed seed PR introduces a crosswalk row referencing an address with no `protocol_contracts` entry, the JOIN to the dim returns no match → no exclusion. Silent-data-corruption pressure is reduced.
2. The two semantic axes (descriptive `contract_type` vs per-pair `relationship_type`) remain analytically independent. Future flavors can slice along either axis without forcing the other to change.
3. Audit trail at PR time: each flavor's IN-list pair documents BOTH "which on-chain contract kinds are eligible for exclusion" AND "which relationship semantics drive exclusion" — two distinct review surfaces.

### §6.B — Flavor configuration: macro vs seed (two-list shape)

Two implementation options for the per-flavor TWO IN-lists:

**(a) In-code macros** (lean recommendation for v1):
```jinja
{%- macro scrubbed_exclusion_contract_types() -%}
    ('treasury', 'bridge', 'pegkeeper', 'premint', 'psm', 'wrapper')
{%- endmacro -%}

{%- macro scrubbed_exclusion_relationship_types() -%}
    ('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')
{%- endmacro -%}
```
PR-reviewed; co-located with derivation logic; tight feedback loop. One macro per filter dimension per flavor (so `_scrubbed` ships TWO macros; `_minimal` ships TWO; etc.).

**(b) Seed-driven configuration** (`metric_flavor_filter_seed.csv`):

| flavor | filter_kind | value | is_exclusion_relevant |
|---|---|---|---|
| `_scrubbed` | `contract_type` | `treasury` | TRUE |
| `_scrubbed` | `contract_type` | `bridge` | TRUE |
| `_scrubbed` | `contract_type` | `pegkeeper` | TRUE |
| `_scrubbed` | `contract_type` | `premint` | TRUE |
| `_scrubbed` | `contract_type` | `psm` | TRUE |
| `_scrubbed` | `contract_type` | `wrapper` | TRUE |
| `_scrubbed` | `relationship_type` | `token_issuer_held` | TRUE |
| `_scrubbed` | `relationship_type` | `token_bridge_lock` | TRUE |
| `_scrubbed` | `relationship_type` | `token_wrap_mint` | TRUE |
| `_scrubbed` | `relationship_type` | `token_collateral_circulating` | FALSE |

Surface configuration to analysts without code change; risk: easier to silently broaden a flavor's exclusion semantic than via PR review.

**Lean: (a) macros in v1**, escalate to seed if flavor count grows past ~5 OR if analyst-driven configuration ergonomics emerge as a friction point. Open question §8 Q15.

### §6.C — `_scrubbed` lock — initial two-list pair

The v1 `_scrubbed` flavor locks TWO IN-lists at this design ratify:

- **`contract_type` IN-list**: `('treasury', 'bridge', 'pegkeeper', 'premint', 'psm', 'wrapper')`
- **`relationship_type` IN-list**: `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')`

Rationale per `contract_type` value:
- `'treasury'`, `'premint'`, `'pegkeeper'` — issuer-controlled contract kinds (`reserve_address_exclusion` umbrella legacy semantic preserved at the address-level descriptive layer).
- `'bridge'` — bridge custody contract kind.
- `'psm'` — peg-stability-module contract kind (e.g., MakerDAO USDC PSM, GUSD PSM). Eligible for exclusion ONLY if the per-pair `relationship_type` also matches (e.g., Sky DssLitePsm holding DAI as `'token_issuer_held'` → both filters match → excluded). The PSM example is the load-bearing case where two-filter beats single-filter (MakerDAO USDC PSM: `contract_type='pegkeeper'` matches, `relationship_type='token_collateral_circulating'` doesn't → not excluded).
- `'wrapper'` — wrap-mint authority contract kind.

Rationale per `relationship_type` value:
- `'token_issuer_held'` — subsumes legacy `('treasury', 'premint', 'pegkeeper')` per-pair semantics into a uniform relationship label.
- `'token_bridge_lock'` — subsumes legacy `'bridge'` per-pair semantic.
- `'token_wrap_mint'` — captures wrapped-token mint authorities. Legacy treated some wrap-mint addresses as `'bridge'` (Wormhole, LayerZero OFT registries); under iteration #3 they get the correct `'token_wrap_mint'` classification but same `_scrubbed` exclusion behavior.

Explicitly excluded from `_scrubbed`:
- `'token_collateral_circulating'` — third-party protocol holdings (MakerDAO USDC PSM). Captured for analytics; not exclusion-relevant. Mirrors legacy behavior (legacy didn't exclude PSM-style holdings).

### §6.D — QH comparison views (downstream impact)

`vw_comparison_stablecoin_{supply, tokenholder_count, dau, transfer_volume_all, transfer_count}` and the aggregator views (`agg_comparison_chain_date`, `agg_comparison_chain_contract_date`) read paired `_scrubbed` + `_all` columns from the wide cubes. **No changes** — they consume cube output, not the crosswalk directly. The cube's `_scrubbed` column shifts from reading bare `is_circulating_for_this_token` to `is_circulating_for_this_token__scrubbed`; downstream views see a stable interface.

### §6.E — `metric_catalog_seed` / `metrics_parity_index.yml`

Read-pattern only. The metric definitions (`stablecoin_supply`, `stablecoin_tokenholder_count`, etc.) continue to reference the same wide-cube columns. **No changes** to the contract surface.

### §6.F — Backfill impact on existing comparisons

When the crosswalk backfill lands (Phase 4), per-chain tolerance bands may need re-calibration. The 763M DAI Polygon bridge case (and similar multi-bridge labels): nextgen `_scrubbed` supply on those chains shifts DOWN once the crosswalk correctly identifies the bridge as `relationship_type='token_bridge_lock'` for ALL its tokens. Legacy comparison expected to align CLOSER post-backfill (legacy already had the multi-token semantics via chain-side `fact_<chain>_stablecoin_bridge_addresses` lookups).

Document the per-chain drift expectation in `documentation/metrics/definitions/supply.md` "Drift expectation" section as part of the backfill PR.

### §6.G — Downstream `ez_<chain>_stablecoin_metrics_by_address_with_labels` (legacy models)

The 26 chain-specific `ez_*` models that consume `_all`, `_p2p`, `_artemis` legacy flavors continue to work — they read legacy facts, not the nextgen dim. **No impact.**

### §6.H — Analyst queries against `gold_protocol_contracts.parent_contract_address`

This is the breaking surface. Consumers using the bare column:
- During transition (Phase 2-4, per iteration #4 lean): the column is renamed `parent_contract_address__deprecated` (Joanna review — loud-broken > silent-wrong). Consumer queries referencing the old name fail loudly with a SQL error, prompting migration to the crosswalk table. The `__deprecated` suffix in the column name self-documents the state.
- Post-retirement (Phase 5): the column is fully dropped. Consumers must read from `gold_protocol_contracts_token_relationships` or the enriched view `vw_protocol_contracts_token_relationships_enriched`.

Inventory + comms ownership: Joanna (analyst surface). The enriched view per Joanna's review (shipped Phase 1) reduces analyst-side friction during the transition window — analysts who would otherwise hand-roll the JOIN get a pre-joined surface immediately.

## §7. Rollout plan — phased migration

Five phases, each with explicit pre-condition checks, success criteria, observability metrics, and rollback steps. Phase boundaries are PR-shaped: each phase = one (occasionally two) PR(s).

### §7.1 — Phase 1: Schema + Seed Creation (additive, dual-write)

**Goal**: introduce the crosswalk table alongside the existing `parent_contract_address` column without touching downstream derivation logic. Pure additive layer.

**Scope**:
- New seed file: `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_token_relationships_seed.csv` with columns `(chain, contract_address, linked_chain, linked_token_address, relationship_type, source_identifier, active_from, active_to, notes)`. Seed initially empty — Phase 2 backfills from existing parent column + `contract_type`.
- New medallion subtree: `raw/raw_protocol_contracts_token_relationships.sql`, `bronze/bronze_protocol_contracts_token_relationships.sql`, `silver/silver_protocol_contracts_token_relationships.sql`, `gold/gold_protocol_contracts_token_relationships.sql` — mirrors the existing `protocol_contracts/` SCD2 stack shape (raw passthrough → bronze normalization → silver current-row view → gold publishable surface). Per §2.A.ii design choice, the crosswalk does NOT use SCD2 windowing; the silver layer is a current-row projection only.
- **Bronze address normalization (Peter ratify, iteration #5)**: the bronze layer applies `LOWER()` to BOTH `contract_address` and `linked_token_address`. EVM contract addresses are case-insensitive on-chain but case-variant in upstream Bronze (depends on the source). Without normalization, the FK to `gold_protocol_contracts.(chain, contract_address)` could fail to match when the source-side address case differs from the dim's stored case. Apply LOWER() at the bronze stage and document the convention in the model's `.sql` header comment.
- **`linked_chain` column ships at Phase 1** (Peter ratify, iteration #5): the column exists from day 1 with same-chain default semantics — backfill rows that don't have explicit cross-chain context set `linked_chain = chain` automatically. Future cross-chain linkages (Wormhole, CCTP, etc.) populate `linked_chain != chain` rows in Phase 4. Schema-stability requirement: every Phase 1 column is present at creation; Phase 4 doesn't add columns.
- **NEW (per Joanna review): analyst-facing enriched view** `vw_protocol_contracts_token_relationships_enriched` — denormalizes the `protocol_contracts × token_relationships` JOIN (the same JOIN the two-filter derivation does in §4.B) for ad-hoc analyst queries. Columns: crosswalk PK + crosswalk `relationship_type` + dim `contract_type`, `protocol_code`, `protocol_name`, `protocol_identifier`, `is_active`. Ships at Phase 1 alongside the gold model so analysts can query the joined surface directly without re-deriving the JOIN. Materialized as a view (no extra storage; query-time JOIN); refresh-free.
- Schema.yml entries with column docs + tests:
  - `unique_combination_of_columns` on `(chain, contract_address, linked_chain, linked_token_address, relationship_type, active_from)` — `relationship_type` is part of the natural key under the multi-row-per-pair semantic (§2.A.ii cardinality notes).
  - `relationships` FK linking `(chain, contract_address)` → `gold_protocol_contracts.(chain, contract_address)`.
  - **Option C belt-and-suspenders on `active_from` (Chris ratify, iteration #5)**: enforce non-NULL at TWO layers — (1) column-level `NOT NULL` constraint in the bronze/silver/gold table DDL (e.g., `active_from DATE NOT NULL DEFAULT '1970-01-01'`), AND (2) dbt `not_null` test in schema.yml. Database-level constraint catches NULL at write time; dbt test catches NULL at scheduled-test time. **Canonical default**: `'1970-01-01'` (epoch sentinel — applies to backfill rows AND live-additions that lack a genuine effective-start timestamp). Rationale: a single canonical default keeps the seed file uniform (no mix of `1970-01-01` for backfill vs `CURRENT_DATE` for live additions — analysts can spot Phase-2 migrated rows at a glance).
  - `not_null` test on the remaining non-null columns: `chain`, `contract_address`, `linked_chain`, `linked_token_address`, `relationship_type`, `source_identifier`.
  - `accepted_values` on `relationship_type` constrained to `['token_issuer_held', 'token_bridge_lock', 'token_wrap_mint', 'token_collateral_circulating']` (v1 vocabulary per iteration #4 uniform-naming convention). Future placeholders (`token_collateral_noncirculating`, `token_lp_circulating`, `token_cex_custody_circulating`, `token_staked_for_governance_held`) may join the list as flavors require them. Extension governance per §8 Q16.
  - **NEW (Porter ratify, iteration #5): dual-write invariant as dbt test** — `dbt_utils.expression_is_true` asserting `(SELECT COUNT(*) FROM gold_protocol_contracts WHERE parent_contract_address IS NOT NULL AND contract_type IN ('treasury','premint','pegkeeper','bridge')) <= (SELECT COUNT(*) FROM gold_protocol_contracts_token_relationships WHERE source_identifier = 'migrated_from_parent_column')` for the Phase 2+ transition window. Ensures every Fork-C5 dim row with a parent linkage has a corresponding crosswalk row. Inverse-direction test (no orphan crosswalk rows whose `source_identifier='migrated_from_parent_column'` references missing dim rows) also recommended via `relationships`-style test.
- `gold_protocol_contracts.parent_contract_address` column STAYS — dual-write window starts here. Existing consumers continue reading the column unchanged.
- `gold_protocol_contracts.contract_type` column STAYS — `'pegkeeper'` REMAINS a valid descriptive value (iteration #4 reversal of the iteration #2/#3 retirement plan; pegkeeper is a legitimate on-chain contract kind label, distinct from any per-pair `relationship_type` semantic on the crosswalk).
- No derivation rewrites. No `vw_evm_address_balances_enriched` changes.

**Pre-condition checks** (before merge):
- `dbt parse --select +gold_protocol_contracts_token_relationships` clean
- `dbt compile --select gold_protocol_contracts_token_relationships` clean
- No existing model depends on a `gold_protocol_contracts_token_relationships` symbol (greenfield — confirm via `dbt ls` upstream)
- Existing `gold_protocol_contracts` consumer surface unchanged (`dbt ls --select +gold_protocol_contracts` produces same downstream set as pre-PR)

**Success criteria** (post-merge):
- Empty crosswalk table exists at `GOLD.PROTOCOLS_METADATA.protocol_contracts_token_relationships`
- Empty `vw_protocol_contracts_token_relationships_enriched` view exists (Joanna-facing surface)
- `dbt test --select gold_protocol_contracts_token_relationships` passes (trivially — empty table)
- No regression in downstream cube parity tests (no derivation changes mean no value drift)

**Observability**:
- `INFORMATION_SCHEMA.TABLES` confirms crosswalk table materialized
- dbt manifest shows the new model in the DAG
- `gold_protocol_contracts` row counts unchanged (no migration yet)

**Rollback**:
- Drop seed file + medallion subtree + schema.yml entries (atomic per-PR revert)
- Snowflake side: ops drops the empty crosswalk table (`DROP TABLE IF EXISTS GOLD.PROTOCOLS_METADATA.protocol_contracts_token_relationships`)
- No downstream impact (no consumers yet)

**Estimated wall time**: 1-2 days. Mechanical SCD2 stack replication; well-precedented pattern.

### §7.2 — Phase 2: Backfill Crosswalk From Existing Single-Parent Rows

**Goal**: populate the crosswalk with one row per existing non-NULL `parent_contract_address` value, carrying the `relationship_type` mapped from the source row's `contract_type` per the iteration #3 vocabulary. PLUS the manual multi-bridge backfill (the load-bearing additions that single-parent schema couldn't express). PLUS the third-party collateral rows (MakerDAO PSM family) captured as `'token_collateral_circulating'` for analytics provenance.

**`relationship_type` derivation from existing `contract_type` (one-shot mapping)**:

| Source `protocol_contracts.contract_type` | Target crosswalk `relationship_type` | Reasoning |
|---|---|---|
| `'treasury'` | `'token_issuer_held'` | Issuer-controlled treasury (token → owns → address) |
| `'premint'` | `'token_issuer_held'` | Issuer-controlled pre-distribution mint vault |
| `'pegkeeper'` | `'token_issuer_held'` | Tether precedent — pegkeeper = issuer-controlled pre-distribution |
| `'bridge'` | `'token_bridge_lock'` | Bridge custody (address → holds-bridge-locked → token) |
| anything else with non-NULL `parent_contract_address` | **SKIP** — audit | Incidental metadata, not exclusion-intent. Verify before discarding (likely a handful of rows). |

**Scope — seed-based migration (iteration #5 Chris reframe)**:

Phase 2 is NOT a SQL `MERGE` / `INSERT` migration. It is a **seed update** — idempotent by construction via dbt's seed-load semantics.

**Migration mechanics**:

1. **One-time export script** (Python or dbt-side, e.g., `dbt_scripts/export_protocol_contracts_token_relationships_seed.py`) reads the current `gold_protocol_contracts` table from production:

   ```sql
   SELECT
     LOWER(pc.chain)                                          AS chain,
     LOWER(pc.contract_address)                               AS contract_address,
     LOWER(pc.chain)                                          AS linked_chain,
     LOWER(pc.parent_contract_address)                        AS linked_token_address,
     CASE pc.contract_type
       WHEN 'treasury'  THEN 'token_issuer_held'
       WHEN 'premint'   THEN 'token_issuer_held'
       WHEN 'pegkeeper' THEN 'token_issuer_held'
       WHEN 'bridge'    THEN 'token_bridge_lock'
     END                                                      AS relationship_type,
     'migrated_from_parent_column'                            AS source_identifier,
     COALESCE(pc.effective_start_ts::DATE, DATE '1970-01-01') AS active_from,
     NULL::DATE                                               AS active_to,
     CONCAT('Migrated from parent_contract_address; legacy contract_type=', pc.contract_type) AS notes
   FROM gold_protocol_contracts pc
   WHERE pc.parent_contract_address IS NOT NULL
     AND pc.contract_type IN ('treasury','premint','pegkeeper','bridge')
     AND pc.is_current = TRUE;
   ```

2. Export output writes to `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_token_relationships_seed.csv`. **Commit the CSV to the repo.** The CSV becomes the canonical content of the crosswalk.

3. `dbt seed --select protocol_contracts_token_relationships_seed --full-refresh` loads the CSV into Snowflake. dbt's seed-load semantics REPLACE the target table's contents on every run — so multiple invocations (Dagster retries, partial-run recovery, manual operator re-execution) all converge on the same state. **Idempotent by construction; no `MERGE` guard needed.**

4. Subsequent backfill additions (Phase 4 multi-bridge, third-party collateral, multi-VM) edit the SAME seed file via PR — each row added with its own distinct `source_identifier` (e.g., `'polygon_bridge_audit_2024_06'`, `'wormhole_registry_v3'`, `'makerdao_psm_analytics_provenance'`). The CSV remains the single source of truth.

**`source_identifier` tagging convention**: every row in the seed carries a `source_identifier` documenting provenance. Phase 2 migration rows use `'migrated_from_parent_column'`; Phase 4 PRs use batch-specific identifiers. This is for forensic + observability use (operators can grep / GROUP BY `source_identifier` to understand the seed's composition); it is NOT a rollback hook (rollback is fix-forward per iteration #5 §7.5 reframe).

**Why seed-based beats SQL migration here**:
- Idempotent by construction — dbt seed-load semantics replace table state from CSV on every run; no MERGE / NOT EXISTS guard required.
- Reviewable in PR — the CSV diff is the canonical change record for any future addition.
- Reproducible — running `dbt seed` from a fresh checkout produces the same crosswalk content regardless of when it runs.
- No Dagster-retry hazard — partial-run retries simply re-replay the seed-load; convergence is automatic.

- Multi-bridge backfill rows added to the seed for known multi-asset addresses (each with `relationship_type='token_bridge_lock'`). Starter list:
  - Polygon PoS bridge (Ethereum side) — DAI, USDC, USDT, MATIC holdings → `'token_bridge_lock'`
  - Wormhole TokenBridge on Ethereum — multi-stablecoin holdings → `'token_bridge_lock'`
  - Arbitrum Gateway bridge — multi-stablecoin holdings → `'token_bridge_lock'`
  - Optimism Gateway bridge — multi-stablecoin holdings → `'token_bridge_lock'`
  - LayerZero OFT registries for multi-deployment stablecoins → `'token_wrap_mint'` (wrap-mint authorities, not lock custody)
  - Circle treasury sets (Ethereum + the 7 CCTP destination chains) → `'token_issuer_held'`
  - Tether treasury sets (Ethereum + Tron + the broader deployment set) → `'token_issuer_held'`
- Each multi-bridge row carries a `source_identifier` documenting provenance.
- **Pegkeeper-PSM audit (load-bearing)**: for the `_4784`-backfilled `pegkeeper` rows, verify each row is genuine issuer-held pre-distribution supply before mapping to `'token_issuer_held'`. Any row that's actually a third-party PSM-style collateral holding (e.g., MakerDAO USDC PSM if it landed under pegkeeper in error) MUST be excluded from the `'token_issuer_held'` mapping and instead migrate to `'token_collateral_circulating'` — analytics provenance preserved, `_scrubbed` exclusion correctly OMITS the PSM-locked USDC. MakerDAO USDC PSM was incorrectly added as a pegkeeper exclusion in the original `_4784` backfill; under iteration #3 the row IS captured (as `'token_collateral_circulating'`) but is NOT exclusion-relevant under `_scrubbed`.
- **Third-party collateral rows (NEW)**: MakerDAO USDC PSM, USDP PSM, GUSD PSM, et al. — migrate as `relationship_type='token_collateral_circulating'`. These rows are captured for analytics provenance; `_scrubbed` flavor's IN-list does NOT include `'token_collateral_circulating'` so they correctly stay circulating.

**Pre-condition checks**:
- Phase 1 merged + crosswalk table empty in `GOLD.PROTOCOLS_METADATA.protocol_contracts_token_relationships`
- Count of `gold_protocol_contracts` rows with non-NULL `parent_contract_address` AND `contract_type IN ('treasury','premint','pegkeeper','bridge')` known (Snowflake query) — used as the expected crosswalk row floor post-backfill
- Per-`contract_type` row breakdown captured for post-backfill audit
- Multi-bridge backfill list reviewed by Bolton + Joanna for completeness
- Pegkeeper-PSM audit list reviewed; rows flagged as `'token_issuer_held'`-correct vs `'token_collateral_circulating'`-recategorize identified

**Success criteria**:
- Post-backfill crosswalk row count >= (count of non-NULL `parent_contract_address` rows in dim where `contract_type IN ('treasury','bridge','peg_stability_mechanism','premint')` — the `reserve_address_exclusion` umbrella) — equality holds for the migration set; multi-bridge backfill + third-party collateral ADD rows beyond
- Empirical row-level identity check: for every (chain, contract_address) in the dim with `parent_contract_address != NULL` AND `contract_type IN ('treasury','bridge','peg_stability_mechanism','premint')` (the `reserve_address_exclusion` umbrella) AND not flagged for recategorize-to-collateral, a crosswalk row exists for `(chain, contract_address, chain, parent_contract_address)` with the correctly-mapped `relationship_type` (per the table above).
- Per-`relationship_type` count check: post-backfill counts roughly match the Phase-1 captured per-`contract_type` breakdown after applying the mapping
- Multi-bridge spot-check: query the crosswalk for `0xBRIDGE` (Polygon PoS bridge address) and confirm DAI + USDC + USDT linkages all present with `relationship_type='token_bridge_lock'`
- MakerDAO USDC PSM spot-check: confirm a crosswalk row EXISTS for `(ethereum, 0xMAKER_USDC_PSM, ethereum, USDC_contract)` with `relationship_type='token_collateral_circulating'` (NOT `'token_issuer_held'`). Verify legacy `_scrubbed` flavor's IN-list does NOT include `'token_collateral_circulating'` so this row is correctly treated as circulating under `_scrubbed`.
- `gold_protocol_contracts.parent_contract_address` unchanged (column still present + same values); `gold_protocol_contracts.contract_type` unchanged (no schema modification)

**Observability**:
- Crosswalk row count metric (one-shot baseline + post-backfill comparison)
- Per-chain breakdown: crosswalk rows per chain (sanity check that the multi-bridge backfill landed where expected)
- Per-`relationship_type` breakdown: confirm `'token_issuer_held'` count ≈ legacy `('treasury','premint','pegkeeper')` row count; `'token_bridge_lock'` count ≈ legacy `'bridge'` count
- `_scrubbed` cube outputs unchanged at this phase (no derivation rewrite yet — wide cubes still read parent column)

**Rollback**:
- Crosswalk stays additive — rollback by deleting all rows except the migrated ones: `DELETE FROM gold_protocol_contracts_token_relationships WHERE source_identifier != 'migrated_from_parent_column'`
- More-invasive rollback: TRUNCATE the crosswalk table; re-run Phase 2 from a clean state
- No downstream impact (Phase 3 hasn't fired yet; nothing consumes the crosswalk)

**Estimated wall time**: 2-3 days for the SQL backfill; +1-2 days for the pegkeeper-PSM audit. Multi-bridge backfill list is the time-dominant artifact (requires analyst review).

### §7.3 — Phase 3: Rewrite `is_circulating_for_this_token` Derivation (per-flavor NOT EXISTS anti-join)

**Goal**: switch the flag derivation from single-parent JOIN to crosswalk-based per-flavor NOT EXISTS anti-join. Wide cubes pick up the new flag column(s) on next incremental run.

**Scope**:
- Update `vw_evm_address_balances_enriched` (and any other view that derives `is_circulating_for_this_token`) to use the §4.B NOT EXISTS pattern parameterized by flavor.
- Replace the existing CASE-WHEN on `(contract_type IN ('treasury','bridge','peg_stability_mechanism','premint') AND parent_contract_address = balance.contract_address)` (the `reserve_address_exclusion` umbrella) with **per-flavor anti-join subqueries** — one per supply flavor. v1 emits two columns:
  - `is_circulating_for_this_token__scrubbed` — anti-join with `relationship_type IN {{ scrubbed_exclusion_relationship_types() }}` (i.e., `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')`)
  - `is_circulating_for_this_token__all` — always TRUE (no anti-join; `_all` flavor has empty exclusion-set)
- Create supporting macros: `scrubbed_exclusion_relationship_types()`, `all_exclusion_relationship_types()`. Co-locate under `macros/comparison/` next to existing `legacy_all_filter.sql`.
- Add a temporary `is_circulating_for_this_token_legacy` column (parallel derivation using OLD `contract_type IN ('treasury','bridge','peg_stability_mechanism','premint') AND parent_contract_address` logic — the `reserve_address_exclusion` umbrella) for the soak window; drop in §7.5.
- Add a backwards-compat bare-column alias `is_circulating_for_this_token` = `is_circulating_for_this_token__scrubbed` per §5.A; bare column drops in §7.5.

**Pre-condition checks**:
- Phase 2 merged + crosswalk populated (row count baseline confirmed)
- Snapshot of current `is_circulating_for_this_token` output on a 30-day window (e.g., USDT, USDC, DAI, PYUSD ETH) saved for post-rewrite identity comparison

**Success criteria**:
- `dbt parse + compile` clean on the changed view + downstream wide cubes
- **Row-level identity check (soak window)**: for each `(chain, address, contract_address, block_date)` tuple in the 30-day soak window, `is_circulating_for_this_token` matches the pre-rewrite value. Divergent rows are EXPECTED on multi-bridge cases (the whole point of the migration); audit divergences are explicable + correct (multi-bridge rows that previously leaked through now correctly flagged).
- Per-token spot-check: USDT (multi-treasury, multi-chain), USDC (CCTP-routed, multi-treasury), DAI (multi-bridge), PYUSD (smaller universe — confidence check)
- `_scrubbed` cube columns shift on next incremental run — verify per-chain `_scrubbed_supply` parity vs legacy IMPROVES (or stays same) on chains where multi-bridge backfill landed

**Observability**:
- Add a debug query: `SELECT chain, contract_address, COUNT(*) FROM <enriched_view> WHERE is_circulating_for_this_token != is_circulating_for_this_token_legacy GROUP BY 1, 2` — counts divergent rows post-rewrite. Should match the audit expectation (multi-bridge rows + new categories).
- Wide cube `_scrubbed_supply` columns: per-chain pre/post snapshots; document expected drift direction (down — fewer addresses circulating after `reserve_balance_zeroing` applies symmetrically across multi-bridge cases).
- QH comparison views: `nextgen_scrubbed_value` shifts; document the expected closure of legacy parity on affected chains.

**NEW Phase 3 invariant test (Porter ratify, iteration #5 — moved earlier from Phase 5)**: ship the address-uniqueness test on `gold_protocol_contracts` AT Phase 3 (not Phase 5 as previously planned). Rationale: Phase 3 is when the derivation switches off `parent_contract_address` for the exclusion decision — at that point, the iteration #2/#3 address-duplicate workaround (one address row per parent linkage) is no longer load-bearing for correctness. The invariant test:

```yaml
- dbt_utils.unique_combination_of_columns:
    combination_of_columns: ['chain', 'contract_address']
    config:
      where: "is_current = TRUE"
```

This test was previously parked at Phase 5 as part of column-retire ceremony. Earlier is better — catching address-duplicate regressions during Phase 3 soak (when the crosswalk-based derivation provides a clean substitute) prevents the test from coming as a surprise at Phase 5. Also gives Phase 4 multi-bridge backfill PRs a stable invariant to lean on (each Phase 4 PR adds crosswalk rows, never new dim duplicates).

**Rollback**:
- Revert the derivation view to single-parent logic (column still present on the dim per dual-write)
- Drop the temporary `is_circulating_for_this_token_legacy` column
- If the address-uniqueness test was added under this Phase 3 PR and now blocks rollback (because pre-Phase-3 dim still has address-duplicate rows under the old workaround), drop the test atomically in the same revert. Re-add at next attempt.
- Wide cubes pick up the reverted flag on next incremental — no schema change
- Snowflake side: no DDL changes needed; just revert the view definition

**Estimated wall time**: 2-3 days. Includes soak-window identity check setup + per-token spot-checks.

### §7.4 — Phase 4: Multi-Bridge + Multi-VM Backfill (extend coverage)

**Goal**: extend the crosswalk with additional multi-asset linkages beyond Phase 2's starter list. Per-VM additions (Solana SPL bridge programs) land here.

**Note (iteration #4)**: the iteration #2/#3 "pegkeeper retirement" cleanup step is **DROPPED** — `contract_type='pegkeeper'` stays as a valid descriptive value on `protocol_contracts` (per ratified two-filter design, pegkeeper is a legitimate on-chain contract kind label). No source-side cleanup of `contract_type='pegkeeper'` rows is needed.

**Scope**:
- Iterative seed additions for newly-discovered multi-asset addresses. Sources:
  - On-chain audit findings from Joanna's `legacy_methodology/asymmetries_verified.md` matrix
  - Bridge protocol documentation as new versions ship
  - Analyst reports surfacing residual divergence on specific contracts
- **Solana SPL bridge programs** (per §2.E multi-VM): Wormhole TokenBridge program ID, Allbridge program ID, etc. Each program-grain row in `gold_protocol_contracts` with `contract_type='bridge'`, vm_type='svm'; crosswalk rows for the multi-mint linkages with `relationship_type='token_bridge_lock'` (or `'token_wrap_mint'` per the underlying mechanism).
- Cross-chain linkages where applicable (CCTP MessageTransmitter on ETH linking to wrapped USDC mints on destination chains — see §2.E cross-chain).
- **Third-party collateral expansion** (continuation of §3.E): iterative addition of analyst-curated `relationship_type='token_collateral_circulating'` rows for major PSM/lending positions discovered post-Phase-2. Low priority for `_scrubbed` parity (not exclusion-relevant); enables future `_strict` flavor adoption.

**Pre-condition checks**:
- Phase 3 merged + the anti-join derivation in production
- Phase 4 backfill list reviewed (Bolton + Joanna) and prioritized by load-bearing impact

**Success criteria**:
- Per-chain `_scrubbed` parity vs legacy CLOSES residual gaps on the backfilled chains (e.g., Polygon DAI bridge: pre-Phase-4 residual ~XXM; post-Phase-4 within parity-warn band)
- Solana SPL bridge programs (if landed) show consistent `reserve_balance_zeroing` flag behavior — `_scrubbed` supply on Solana drops by the bridge-program-owned ATA balances; verify via spot-check
- No regression on already-correct rows: row-level identity check on non-affected (chain, contract_address) tuples shows zero divergence

**Observability**:
- Per-PR row-count delta on the crosswalk (each backfill PR adds N rows; document N + sample row context in PR body)
- Per-affected-token `_scrubbed_supply` delta on the chain — pre vs post backfill snapshot
- Cross-chain linkages: if a CCTP message-transmitter row is added, downstream USDC supply on destination chains should adjust accordingly

**Rollback**:
- Per-row: delete the specific crosswalk rows added by the offending Phase 4 PR (`DELETE FROM gold_protocol_contracts_token_relationships WHERE source_identifier = '<specific_PR_identifier>'`)
- More-invasive: revert the Phase 4 PR's seed changes; re-run seed to re-materialize the crosswalk from scratch (idempotent if Phase 2 backfill SQL is preserved)
- No code changes; backfill is purely seed-data updates

**Estimated wall time**: ongoing iterative. Initial wave: 3-5 days for Wormhole + CCTP + LayerZero + Maker Multi-Collateral + the Solana SPL bridge programs. Later additions on a per-discovery cadence.

### §7.5 — Phase 5: Sunset `parent_contract_address` Column

**Goal**: retire the deprecated `parent_contract_address` column on `gold_protocol_contracts` once consumer migration is complete.

**Scope**:
- Audit all consumers of `gold_protocol_contracts.parent_contract_address` (or its transition-window-renamed form `parent_contract_address__deprecated` per §3.D Option (b) iteration #4 lean). Grep across `nextgen_dbt/`, `dbt/` (legacy), and external repos (`huntress`, `gokustats-back-end`, `artemis-stablecoins-v2`). Document each + provide migration path (read from crosswalk instead, or from `vw_protocol_contracts_token_relationships_enriched` for ad-hoc analyst queries).
- Migrate each consumer in its own PR (parallel-fire where possible). Each migration: replace `parent_contract_address` lookups with a JOIN to `gold_protocol_contracts_token_relationships` filtered to the relevant `(contract_address, linked_chain, linked_token_address)` tuple, OR a SELECT from the enriched view.
- Drop `parent_contract_address` (or `__deprecated` aliased form) column from the dim seed + medallion + schema.yml + downstream model column references.
- Drop the temporary `is_circulating_for_this_token_legacy` column from `vw_evm_address_balances_enriched`.
- Drop the bare-column alias `is_circulating_for_this_token` (kept as `__scrubbed` alias during transition per §5.A); consumers must use the explicit `__<flavor>` suffixed column.
- The address-uniqueness invariant test on `gold_protocol_contracts.(chain, contract_address)` was already added in Phase 3 (per iteration #5, Porter ratify); no test addition needed at Phase 5.

**Pre-condition checks**:
- All consumers migrated (grep returns zero references to `parent_contract_address`)
- Crosswalk stable across Phases 2-4 (no row-count regressions; analyst sign-off on multi-bridge coverage)
- 60-day observability window post-Phase-3 showing no semantic drift attributable to the rewrite

**Success criteria**:
- `gold_protocol_contracts` no longer has `parent_contract_address` column
- All downstream consumers green (`dbt test`, parity views, QH comparison)
- Address-uniqueness invariant test (added at Phase 3 per iteration #5) continues to PASS — was failing under single-parent abuse on multi-bridge addresses

**Observability**:
- `INFORMATION_SCHEMA.COLUMNS` confirms column dropped
- dbt manifest no longer references the column
- Snowflake query history shows zero references to `parent_contract_address` in the trailing 30 days

**Rollback posture — fix-forward (iteration #5 Chris reframe; rollback complexity DISSOLVED)**:

The earlier iterations engineered a rollback path (restore `parent_contract_address` from the crosswalk via various heuristics). Iteration #5 ratify: rollback is **theoretical, not engineered**. The Phase 5 column drop is not an operation we plan to undo. If something goes wrong post-Phase-5, the response is fix-forward (file a follow-up PR to add back specific functionality consumers needed) — not "restore the deprecated column."

Practical implication: `parent_contract_address` stays in the dim through Phases 2-4 as a **near-term documentation column** (consumers reading it still get back values, but the design's exclusion-decision derivation no longer uses it post-Phase-3). When consumer migration completes (Phase 5 grep returns zero references), the column drops. No rollback procedure is engineered.

If a critical consumer is discovered AFTER the Phase 5 drop and can't migrate to the crosswalk fast enough, the fix-forward response is:
- Open a follow-up PR that adds a view-resolved alias surfacing the column from the crosswalk (e.g., re-exposed via `vw_protocol_contracts_legacy_aliased` or similar)
- That follow-up PR is reviewed, tested, and merged as ordinary forward work — not as a rollback of Phase 5.

The crosswalk + the analyst-enriched view are the canonical surfaces post-Phase-5; consumer ergonomics gaps get filled via additive surfaces, not by un-dropping deprecated columns.

**Estimated wall time**: 3-5 days post Phase 4 (consumer migration dominates; the column drop itself is <1 day).

### §7.6 — Per-phase blocking summary

```
Phase 1 (schema + seed)        ─────────► blocks Phase 2
                                              ▼
Phase 2 (backfill from parent) ─────────► blocks Phase 3
                                              ▼
                              ┌─────────► Phase 3 (anti-join derivation)
                              │
Phase 4 (multi-bridge + SVM)  ┤  ─────────► parallel with Phase 3 (additive)
                              │
                              └─────────► both block Phase 5
                                              ▼
                                         Phase 5 (column retire)
```

- Phase 2 ⊥ Phase 3 (Phase 2 must land first; Phase 3 reads Phase 2's data).
- Phase 3 ∥ Phase 4 (parallel; Phase 4 is additive seed data, Phase 3 is derivation rewrite).
- Phase 5 ⊥ Phase 3 AND Phase 4 (both must settle first).

## §8. Open questions

1. **Address with mixed `relationship_type` across tokens** — iteration #3's crosswalk naturally permits same address carrying `relationship_type='token_issuer_held'` for token A and `relationship_type='token_bridge_lock'` for token B. Empirical scan: single examples are rare (most multi-token addresses are uniform-bridge or uniform-owner). The schema permits it. Seed-curation discipline: flag mixed-type addresses in PR review (often signals upstream classification ambiguity). No schema action; add to PR checklist.

2. **Crosswalk table per-chain or cross-chain `linked_token_address`?** A bridge address on Ethereum may "link to" tokens that exist on multiple destination chains (e.g., CCTP message transmitter on ETH that mints/burns USDC on Avalanche / Solana / etc.). Two design choices:
   - **(a) Per-chain crosswalk**: `linked_token_address` is on the SAME chain as `contract_address`. Cross-chain bridges are modeled by emitting one crosswalk row per (source_chain, source_address) → (destination_chain, destination_address) pair via a separate `destination_chain` column on the crosswalk.
   - **(b) Cross-chain crosswalk**: `linked_token_address` may be on a different chain; the crosswalk carries `linked_chain` alongside. Single-row representation of cross-chain linkage.
   
   Lean: **(b)** — adds one column (`linked_chain`) for clarity; avoids splitting cross-chain bridge linkages into two separate "in-chain" rows that would mis-suggest the bridge holds the destination token on the source chain. Confirm with Chris before Phase 2 schema lock.

3. **Time-bound validity (`active_from` / `active_to`)?** Bridge addresses can rotate (a protocol upgrades from `0xBRIDGE_V1` to `0xBRIDGE_V2`; V1 still holds residual balance). Multi-row crosswalk with time bounds captures the history correctly:
   - `(polygon, 0xBRIDGE_V1, USDC, active_from='2023-01-01', active_to='2024-06-01')`
   - `(polygon, 0xBRIDGE_V2, USDC, active_from='2024-06-01', active_to=NULL)`
   
   `is_circulating_for_this_token` evaluated at a snapshot_date filters the crosswalk by `(active_from <= snapshot_date AND (active_to IS NULL OR active_to > snapshot_date))`. Open Q: do we need this in v1? Lean: **yes** — protocol upgrades are common enough that capturing the history at crosswalk-row grain is cheaper than retroactively patching. Add `active_from` + `active_to` columns to v1 schema; default `active_to = NULL` (currently active).

4. **`parent_contract_address` hard-deprecate (Phase 5) OR keep for backwards-compat?** Two paths:
   - **Hard-deprecate**: drop the column at Phase 5. Cleanest end-state. Forces consumer migration on a deadline.
   - **Keep as view-resolved alias indefinitely**: column stays computed via `LISTAGG(linked_token_address)` from the crosswalk. Consumers reading the bare column see comma-separated values; obvious signal that the shape changed. Backwards-compat preserved at the cost of perpetual indirection.
   
   Lean: **hard-deprecate with a clear deadline** (e.g., 60 days post Phase 4 backfill completion). The transition-window approach per iteration #4 + Joanna review is the `__deprecated` rename (§3.D Option (b), §8 Q20); not as a permanent fixture.

5. **Address vs `(address, chain)` composite uniqueness on the crosswalk**: crosswalk natural key is `(chain, contract_address, linked_token_address)` — chain is always present. But the `contract_address` field references the dim's address column; whether dim address-uniqueness is `(chain, contract_address)` or `(artemis_chain_id, contract_address)` affects the FK shape. Lean: use `(artemis_chain_id, contract_address)` for both since `artemis_chain_id` is the immutable surrogate; document the FK explicitly.

6. **Crosswalk scope — supply zeroing only or broader?** The dispatch asked whether the crosswalk also captures DAU / transfer relationships. Current design: crosswalk is scoped to **address-to-token holdings** (balance-grain `reserve_balance_zeroing`). DAU + transfer relationships (e.g., "this CEX address routes X stablecoin transfers") would be a DIFFERENT crosswalk concept — different filter set, different semantic. Recommendation: **keep crosswalk scoped to balance-grain `reserve_balance_zeroing`** for v1; if a transfer-grain analog is needed, design a separate `protocol_contracts_transfer_routings` (or similar) crosswalk with its own derivation pattern. Don't conflate the two.

7. **Crosswalk migration tooling**: do we provide a one-shot migration script (`run_migration.sql` or `dbt seed --select protocol_contracts_token_relationships_seed --full-refresh`) to populate the crosswalk from current `parent_contract_address` values? Lean: **yes** — a SQL script or seed file shipped in Phase 2 that captures the migration logic. Reproducible + auditable.

8. **Backfill ownership + cadence**: who curates the multi-bridge linkages, and how often? Lean: **Joanna + Bolton co-own** the seed file; updates land via PR + analyst review. Cadence is "as discovered" — not scheduled; new linkages enter the seed when an analyst surfaces a need.

9. **Crosswalk scoping — shared global vs per-VM** (per §2.E): single `gold_protocol_contracts_token_relationships` table covering ALL VMs vs per-VM sharding (`gold_evm_*`, `gold_svm_*`, etc.). Lean: **shared global** for v1 — the crosswalk is a thin two-column linkage table and the existing `protocol_contracts` dim is also unified. If per-VM sharding ever lands on the dim, the crosswalk can shard symmetrically. Revisit at Phase 2 schema lock.

10. **SVM grain choice — program vs ATA** (per §2.E): SPL bridge programs own per-mint Associated Token Accounts (ATAs); pick the program as the crosswalk-row `contract_address` (analyst-facing semantic) vs each ATA individually (on-chain literalism). Lean: **program-grain** mirrors EVM bridge semantic. ATAs can co-exist as their own `protocol_contracts` entries if downstream consumers need ATA-level `reserve_balance_zeroing`. Per-VM ratify pre Phase 4 SVM rollout.

11. **Anti-join performance under the two-filter pattern — PRE-Phase-3 EXPLAIN audit (Slydell, iteration #5 concrete test plan)**: the two-filter derivation does TWO table reads per balance row (`protocol_contracts` JOIN + crosswalk EXISTS). v1 scale is small (thousands of rows on both tables) so per-row evaluation should remain cheap, but EXPLAIN-confirm before Phase 3 ships — a post-Phase-3 discovery of regression would require rolling back Phase 3 itself.

    **Concrete test plan** (Bolton + Slydell, blocks Phase 3 PR merge):
    
    a. **Clone representative chain's fact table into dev**: `python dbt_scripts/clone_object_into_dev_schema.py fact_evm_address_balances` (or per-chain `fact_<chain>_balances` if not yet unified). Pick Ethereum as the largest-scale representative.
    
    b. **Seed the crosswalk with Phase-2-equivalent row count**: load `protocol_contracts_token_relationships_seed.csv` into `DEV_<USERNAME>.PROTOCOLS_METADATA.protocol_contracts_token_relationships`. Confirm row count matches Phase 2 expected (~hundreds of rows for the migrated parent linkages + multi-bridge starter set).
    
    c. **Run EXPLAIN on a representative `vw_evm_address_balances_enriched`-shaped query** with a 7-day window filter on `block_date`:
    
    ```sql
    EXPLAIN
    SELECT
      balance.chain, balance.address, balance.contract_address, balance.balance_usd,
      NOT EXISTS (
        SELECT 1
        FROM protocol_contracts_token_relationships pctr
        JOIN protocol_contracts pc
          ON pc.chain = pctr.chain AND pc.contract_address = pctr.contract_address AND pc.is_current = TRUE
        WHERE pctr.chain = balance.chain
          AND pctr.contract_address = balance.address
          AND pctr.linked_chain = balance.chain
          AND pctr.linked_token_address = balance.contract_address
          AND pc.contract_type IN ('treasury','bridge','pegkeeper','premint','psm','wrapper')
          AND pctr.relationship_type IN ('token_issuer_held','token_bridge_lock','token_wrap_mint')
          AND (pctr.active_to IS NULL OR pctr.active_to > balance.block_date)
          AND pctr.active_from <= balance.block_date
      ) AS is_circulating_for_this_token__scrubbed
    FROM PC_DBT_DB.PROD.fact_evm_address_balances balance
    WHERE balance.block_date >= dateadd('day', -7, current_date)
      AND balance.chain = 'ethereum'
    LIMIT 10000;
    ```
    
    Also run EXPLAIN on the CURRENT single-parent JOIN derivation (the iteration #2-pre-Phase-3 baseline) against the same dev clone for comparison.
    
    d. **Success criteria**:
    - **Partition-pruning preserved**: EXPLAIN output shows `<7 day partitions> selected of <total partitions>` on `fact_evm_address_balances` — proves `block_date` predicate pushed down. If partition prune count is `<total>` or close to total, the anti-join is dragging in too much data.
    - **Scan bytes within +20% of baseline**: post-rewrite scan bytes (per the EXPLAIN's `<scan size>` indicator) should be at most 1.2× the single-parent baseline. Larger regression triggers materialization fallback (sub-bullet f).
    - **Join plan is `LeftOuterJoin + 2× Aggregate`** (NOT `NestedLoop [CORRELATED]` or `Filter` over correlated SELECT) — Snowflake's canonical `NOT EXISTS` rewrite is `LeftOuterJoin` against the subquery, gated by a 2× `Aggregate` `GROUP BY` on `SYSTEM$DISTINCT_ID()` plus the outer-row columns. This is a bulk hash join executed in one pass, not a per-row nested loop. The earlier draft of this criterion expected `HashJoin [ANTI]`; that operator is NOT emitted by Snowflake for `NOT EXISTS` — corrected post-Slydell audit (2026-05-19). `NestedLoop` indicates predicate-pushdown failure; flag immediately.
    - **No `Cartesian` joins** in the plan tree.
    - **Per-row cost projection**: divide total scan cost by row count; confirm <50µs amortized per balance row at warehouse size = production tier.
    
    e. **Documentation deliverable**: Slydell writes a 1-page memo with: EXPLAIN output (before + after), per-criterion pass/fail, recommendation (proceed / materialize / reshape). Attach as a comment on the Phase 3 PR.
    
    f. **Materialization fallback (if EXPLAIN regression)**: if any success criterion fails, the alternative is to materialize the per-flavor flag matrix as a `(chain, address, contract_address, is_circulating_for_this_token__scrubbed, is_circulating_for_this_token__minimal, ...)` lookup table refreshed per dim/crosswalk update. Cost: +one model + nightly refresh job. Benefit: anti-join collapses to a `LEFT JOIN ... USING (chain, address, contract_address)`, predicate-prunable, no per-row evaluation. Reserve as plan-B.

12. **Pegkeeper-retirement migration timing**: Phase 2 backfill maps `contract_type='pegkeeper'` rows to crosswalk `relationship_type='token_issuer_held'` (per iteration #3 vocabulary; pegkeeper = issuer-controlled per Tether precedent); Phase 4 cleans up the SOURCE-side `protocol_contracts.contract_type` so future entries can't reintroduce the retired type. Is this two-step sequencing right, or should the source-side cleanup happen IN Phase 2 (alongside the crosswalk backfill)? Lean: **keep two-step** — Phase 2's anti-join hasn't fired yet, so `protocol_contracts` is still the live exclusion-decision source via legacy derivation; touching `contract_type` mid-Phase-2 would mid-flight-change the legacy CASE-WHEN's input set. After Phase 3's rewrite makes `contract_type` purely descriptive, the cleanup is safe.

13. **`source_identifier` provenance taxonomy**: should we enforce a controlled vocabulary on `source_identifier` (e.g., `migrated_from_parent_column`, `wormhole_registry_v3`, `manual_audit_<YYYYMM>`, `cctp_attestation_<YYYYQQ>`) or leave it free-text? Lean: **soft-controlled** — document the conventions in the schema.yml column doc; don't enforce via test (too brittle when new sources appear). Free-form text with audit pressure.

14. **Crosswalk row UPDATE semantics under SCD2 retire-flag**: when a crosswalk row's `relationship_type` needs to change (e.g., a treasury address gets reclassified to bridge due to new on-chain evidence), do we (a) UPDATE the row in place, (b) close the existing row via `active_to=NOW()` and INSERT a new row with the updated type, or (c) require both — close-and-new for type changes, in-place UPDATE for cosmetic changes (notes, source_identifier)? Lean: **(b) close-and-new for any column change EXCEPT `notes`/`source_identifier`** — preserves the audit trail at row grain. UPDATE-in-place reserved for cosmetic/provenance edits. Document the discipline in the schema.yml; consider a post-hook test that flags any active row whose `active_from` differs from the SCD2 effective start.

15. **`protocol_contracts.contract_type` taxonomy — keep `treasury` / `premint` / `pegkeeper` distinguished or collapse?** Iteration #4 keeps all three as separate descriptive values on `protocol_contracts.contract_type`. They're all in the `_scrubbed.contract_type` IN-list (so exclusion-equivalent under `_scrubbed`), but distinguishing them at the descriptive layer:
    - **(a) Keep distinguished** (current): preserves analyst-facing nuance ("Tether premint vault" vs "Circle reserve treasury" vs "Sky pegkeeper"). Useful for breakdown reporting; `_minimal` flavor's IN-list differs across them.
    - **(b) Collapse to single `'issuer_held'` value**: simpler enum, fewer audit decisions per row. Risk: loses analyst-facing semantic distinctions.
    
    Lean: **(a) keep distinguished**. The descriptive layer should stay rich; collapsing only happens at the flavor IN-list layer (e.g., `_scrubbed` collapses them all into one filter group).
    
    Separately on the OTHER axis (flavor-config implementation): **per-flavor IN-lists as in-code macros vs seed**. Per §6.B, two options. Lean: **macros in v1**, escalate to seed if flavor count grows past ~5.

16. **`relationship_type` enum extension governance**: adding a new value (e.g., `token_lp_locked`, `token_staked_for_governance`) requires:
    - Directionality declaration (address-side or token-side agent) — §2.A directionality table
    - Plain-English read pattern — §2.A vocabulary table
    - Per-flavor inclusion decision — explicitly enumerate whether each existing flavor's IN-list adds this value or not
    - Backfill strategy if existing crosswalk rows should reclassify (rare but possible)
    
    Lean: codify as a PR-checklist + schema.yml column doc. Reject seeds adding rows with undocumented `relationship_type` values. Per-VM ratify for VM-specific extensions (e.g., a `token_svm_ata_authority` value SVM-only).

17. **Initial `relationship_type` enum completeness audit**: are the four v1 values (`token_issuer_held`, `token_bridge_lock`, `token_wrap_mint`, `token_collateral_circulating`) sufficient for v1 stablecoin scope? Known gaps:
    - **CEX custody addresses**: legacy treats them as `_artemis` arm exclusion only, not `reserve_address_exclusion`. Under iteration #4 they would be `'token_cex_custody_circulating'` (reserved placeholder in §2.A.iii) — present in crosswalk for analytics but not exclusion-relevant under `_scrubbed`. v1 scope: defer; not load-bearing for current parity.
    - **DEX LP positions**: USDC half of Uniswap V3 USDC/ETH pool. Analytically distinct from issuer-held / bridge / wrap / collateral. Defer for v1; add as `'token_lp_circulating'` (reserved placeholder) if a flavor needs it.
    - **Staking lockups**: stETH staked in Lido withdrawal queue, etc. Defer for v1; reserved as `'token_staked_for_governance_held'`.
    
    Lean: ship the 4-value v1 enum + governance protocol for additions. Don't over-design.

18. **Multiple `relationship_type` rows for the same address-token pair**: schematically permitted by composite key `(chain, contract_address, linked_chain, linked_token_address, relationship_type, active_from)`. Example: a contract that's BOTH a bridge-lock AND an issuer-held address for the same token (rare; e.g., a treasury-managed bridge). Open Q: do we expect this? Lean: **rare; require explicit analyst sign-off**. If it occurs, both rows participate independently in per-flavor anti-joins.

19. **Analyst-facing enriched view at Phase 1 (per Joanna review)** — should `vw_protocol_contracts_token_relationships_enriched` ship at Phase 1 (denormalizing the 2-table JOIN) or defer until Phase 3 (after the derivation rewrite consumes the same JOIN)? Joanna's argument: analysts will start exploring the crosswalk the moment it lands (Phase 2 backfill is when curation begins); having a pre-joined view from day 1 prevents N analysts from each writing their own JOIN. Counter-argument: the view is "free" in storage (it's a view, not a materialized table) but adds a model to maintain.
    
    Lean: **(a) ship the enriched view at Phase 1** per Joanna. Cost: ~30 min to author the view + schema.yml entry. Benefit: analyst-surface uniformity from day 1. Documented as part of §7.1 scope.

20. **`parent_contract_address` sunset — LISTAGG vs `__deprecated` rename (per Joanna's silent-wrong-answer concern)**: §3.D Option (a) (view-resolved LISTAGG returning comma-separated multi-parent values) silently changes the column shape — consumers reading it as a single-VARCHAR scalar would silently get back malformed data when multi-parent rows appear. Joanna's concern: silent shape changes invite silent-wrong-answer bugs. Two safer alternatives:
    - **(a) LISTAGG (current Option a)** — comma-separated multi-parent values. Visible-but-easy-to-miss change.
    - **(b) `__deprecated` suffix rename** — rename the column to `parent_contract_address__deprecated` during the transition phase. Any consumer query referencing the old name BREAKS LOUDLY. Forces migration via SQL failures (acceptable cost per Joanna; silent-wrong > loud-broken).
    - **(c) View-resolved scalar with single representative + dedicated multi-parent flag column** — `parent_contract_address` = `LISTAGG[0]` (first by lexicographic), `parent_contract_address_is_multi` = boolean signaling "this address has multiple parent linkages; query the crosswalk for the full set." Mid-friction option.
    
    Lean: **(b) `__deprecated` rename for Phase 4 transition window** per Joanna. Updates §3.D recommendation. Loud breakage > silent corruption. Consumers see a clear SQL error pointing them to the crosswalk migration; the explicit `__deprecated` suffix in the column name self-documents the deprecation state.

## §9. Implementation sequencing

### §9.A — Phase ordering + worker assignments

| Phase | Owner (primary) | Reviewer(s) | Estimated effort | Calendar position |
|---|---|---|---|---|
| Phase 1 (schema + seed; crosswalk shape + `relationship_type` enum) | Peter | Bolton + Chris | 1-2 days | Post wide-cube cutover (#4785 merge + soak settles) |
| Phase 2 (backfill + `contract_type`→`relationship_type` mapping + pegkeeper-PSM audit) | Peter (SQL) + Bolton (audit) | Joanna (multi-bridge + pegkeeper audit) + Chris | 2-3 days, +1-2 days for audit | Immediately after Phase 1 lands |
| Phase 3 (anti-join derivation rewrite — single NOT EXISTS against crosswalk) | Peter | Bolton (semantic) + Slydell (EXPLAIN check) | 2-3 days | After Phase 2 lands + post-merge soak (~3 days observability) |
| Phase 4 (multi-bridge + SVM backfill + third-party collateral expansion) | Joanna (drives multi-bridge + collateral list) + Peter (PR mechanics) | Bolton + Chris | 3-5 days initial; ongoing iterative thereafter | Parallel with Phase 3; first wave lands within Phase 3 + 1 week. Iteration #4 update: pegkeeper-retirement cleanup is DROPPED — `contract_type='pegkeeper'` stays as valid value. |
| Phase 5 (column retire — `parent_contract_address` drop) | Peter (drop SQL) | Bolton + Joanna (consumer migration) | 3-5 days post Phase 4 | After 60-day Phase 3 observability window + consumer migration grep returns zero refs |

**Total wall time end-to-end**: ~3-4 weeks if Phases 3 + 4 fire parallel and consumer migration in Phase 5 doesn't surface unforeseen external repo touchpoints. Extends if multi-VM (SVM SPL bridge) coverage requires substantial analyst audit in Phase 4.

### §9.B — Cross-fleet asks

- **Engineering fleet (artemis-quality-hub)**: minimal expected impact. QH consumes the `_scrubbed` cube columns; the column SHAPE doesn't change in this design — only the underlying flag derivation. Engineering DOES NOT need a frontend update for this design.
- **gokustats-back-end (Samir, iteration #5 detail)**: explicit Dagster wiring updates:
  - **Asset-group placement**: the new crosswalk SCD2 stack (`raw_*`, `bronze_*`, `silver_*`, `gold_*`) lands in a `protocol_contracts_metadata` asset group on the gokustats side. If a `chains_metadata` analog exists, mirror that pattern; otherwise create the new group at Phase 1 PR time. Samir confirms placement during Phase 1 PR review.
  - **Companion manifest-refresh PR in gokustats-back-end**: every dbt-side PR that adds new models requires a gokustats manifest re-export (the `dbt_manifest.json` consumed by Dagster's `@dbt_assets` decorator). Open the companion PR at the same time as the Phase 1 dbt PR; both merge together. Per fleet `/add-nextgen-variable` skill convention (also covers dbt-vars; here it's just the manifest refresh).
  - **Phase 3 PR bundles a `lookback_days=95` backfill at merge**: when the Phase 3 derivation rewrite lands, the wide cubes need a one-time 95-day re-derivation to backfill `is_circulating_for_this_token__scrubbed` history under the new logic. Bundle the var-flagged backfill in the same PR as the derivation change so the cubes converge on the new derivation in a single Dagster run. Document the var in the Phase 3 PR body (`--vars '{"lookback_days": 95}'`).
  - **Phase 4 multi-VM additions require explicit deps**: when SVM SPL bridge programs (or other multi-VM linkages) land in the crosswalk, the per-VM Dagster assets (`@asset` decorators on the SVM / MoveVM / NEARVM / TVM / XRPL sides) must declare an explicit dependency on the crosswalk asset. Mirrors the existing pattern where per-VM facts depend on shared dim assets. Samir reviews per-VM PRs as they land.
- **Slydell (Snowflake cost + EXPLAIN)**: PRE-Phase-3 EXPLAIN audit per §8 Q11 concrete test plan. Blocks the Phase 3 PR merge. Deliverable: 1-page memo with EXPLAIN output + per-criterion pass/fail + proceed/materialize/reshape recommendation.
- **Joanna (analyst-facing)**: Phase 2 + Phase 4 seed-curation ownership (the seed CSV is Joanna + Bolton co-owned); Phase 5 consumer comms (analyst dashboards / Hex / Notion queries that reference `parent_contract_address`). Analyst enriched view (`vw_protocol_contracts_token_relationships_enriched`) ships at Phase 1 per §7.1.
- **Porter (semantic review)**: dual-write invariant test review at Phase 1 PR (per §7.1 dbt `expression_is_true` addition); address-uniqueness test review at Phase 3 PR (moved earlier from Phase 5 per iteration #5).

### §9.C — Calendar / dispatch sequencing relative to other in-flight work

This design lands on the **post-wide-cube-cutover** calendar. Dependencies:

1. **PR #4785 (wide-cube cutover)** must merge + observe a stable soak before Phase 1 starts. Justification: the anti-join derivation rewrite (Phase 3) operates on `is_circulating_for_this_token` which feeds the wide cubes' `_scrubbed` columns. Doing both simultaneously compounds risk.
2. **Joanna's `_p2p` / `_artemis` Option C metric-tier drop PR** — orthogonal but lands in the same cutover wave. Phase 1 (this design) waits for that wave to complete to keep cross-PR conflict surface minimal.
3. **View-tier refactor (GH issue #4740)** — orthogonal; no interaction.

Estimated dispatch sequence:

- Week 0: PR #4785 cutover merges + initial soak (~3 days observability)
- Week 1: Phase 1 PR opens + lands (this design's Phase 1)
- Week 1-2: Phase 2 backfill PR + initial multi-bridge starter list
- Week 2: Phase 3 anti-join derivation rewrite PR
- Week 2-3: Phase 4 multi-bridge + SVM backfill (iterative)
- Week 4+: Phase 5 column retire PR (after 60-day Phase 3 observability)

### §9.D — Pre-flight checklist (Phase 1 readiness)

Before Phase 1 PR opens, confirm:
- [ ] PR #4785 (wide-cube cutover) merged + stable
- [ ] `_scrubbed` parity vs legacy on top-20 stablecoin contracts within published tolerance bands
- [ ] No open blockers on the `protocol_contracts` SCD2 stack (i.e., the dim itself is in a stable state)
- [ ] Multi-bridge starter list (Phase 2) drafted + reviewed
- [ ] **Pegkeeper-PSM audit list drafted** — for each existing `contract_type='pegkeeper'` row in `protocol_contracts`, verify it's genuine issuer-held pre-distribution supply (correctly maps to `relationship_type='token_issuer_held'`) vs a third-party PSM-style collateral holding (correctly maps to `relationship_type='token_collateral_circulating'` — captured for analytics, NOT exclusion-relevant under `_scrubbed`). MakerDAO USDC PSM is the load-bearing test case — confirm it's flagged for `'token_collateral_circulating'` migration, not `'token_issuer_held'`.
- [ ] **`relationship_type` enum v1 lock**: confirm initial vocabulary `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint', 'token_collateral_circulating')` is sufficient for v1 stablecoin scope; document any deferrals (CEX custodial, LP positions, staking) as Q17-type future-extension placeholders
- [ ] **`_scrubbed` two-list lock (iteration #4)**: confirm initial `_scrubbed` filter pair is:
  - `contract_type` IN-list: `('treasury', 'bridge', 'pegkeeper', 'premint', 'psm', 'wrapper')`
  - `relationship_type` IN-list: `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')` — explicitly NOT `'token_collateral_circulating'`
  - Both load-bearing for two-filter parity with legacy
- [ ] **Pre-Phase-3 EXPLAIN audit ask submitted to Slydell** (per §8 Q11 escalation from Lumbergh review): EXPLAIN PLAN on representative two-filter derivation query; confirm no per-row cost regression vs current single-parent JOIN. Blocks Phase 3.
- [ ] **Analyst enriched view (`vw_protocol_contracts_token_relationships_enriched`)** drafted alongside crosswalk gold model per §8 Q19 / Joanna review — ships at Phase 1 (not deferred)
- [ ] **`parent_contract_address__deprecated` rename strategy** confirmed for transition window per §8 Q20 / Joanna review (loud-broken over silent-wrong)
- [ ] Slydell pre-flight: crosswalk-table cost projection (negligible — small table)
- [ ] Samir pre-flight: Dagster job-group placement confirmed for the new crosswalk medallion subtree
- [ ] **Iteration #5 additions**:
  - [ ] `active_from NOT NULL` enforced at BOTH column-level DDL (`DEFAULT '1970-01-01'`) AND dbt `not_null` test (Option C belt-and-suspenders per Chris)
  - [ ] Phase 2 seed export script drafted (`dbt_scripts/export_protocol_contracts_token_relationships_seed.py` or similar); CSV idempotency confirmed via dbt seed-load semantics
  - [ ] Bronze `LOWER()` normalization applied to both `contract_address` and `linked_token_address`
  - [ ] `linked_chain` column present from Phase 1 (same-chain default)
  - [ ] Dual-write invariant dbt test (`expression_is_true`) drafted per Porter ratify
  - [ ] CLAUDE.md (or sibling `/context` doc) guidance section drafted per §10 — included as part of Phase 1 PR scope
  - [ ] §11 immediate-populate records reviewed; MakerDAO USDC PSM + Polygon Matic Bridge multi-token + PR #4792 retag rows confirmed for inclusion
  - [ ] Pre-Phase-3 EXPLAIN audit memo drafted by Slydell per §8 Q11 concrete test plan

### §9.E — Cancellation / pause criteria

If during any phase:
- Phase 3 row-level identity check shows MORE than the expected multi-bridge-correction divergences (e.g., unexplained `reserve_balance_zeroing` flag flips on contracts not in the Phase 2/4 backfill list) → PAUSE Phase 3; audit the divergences; only proceed once each divergence is explicable + correct.
- Phase 4 backfill row triggers a `_scrubbed` value REGRESSION (parity vs legacy WORSENS instead of improving) → INVESTIGATE the specific multi-bridge row; verify the linkage is correct; possibly revert the row.
- Phase 5 consumer migration grep surfaces an unforeseen high-volume consumer (e.g., a Notion query suite reading `parent_contract_address` that takes >2 weeks to migrate) → PAUSE Phase 5; extend the deprecation window; complete consumer migration first.

## §10. CLAUDE.md guidance expansion (Phase 1 PR scope)

The relationship_type vocabulary + directionality conventions are load-bearing knowledge that future contributors (human + agent) need to reach for when adding new crosswalk rows, debating governance for new types, or wiring derivation. They should NOT be re-derived from this design doc each time. Phase 1 PR scope MUST include a dedicated `relationship_type`-vocabulary section in `nextgen_dbt/CLAUDE.md` (or a sibling `/context` doc such as `nextgen_dbt/documentation/contracts/relationship_type_vocabulary.md` if `CLAUDE.md` is judged too dense for inclusion).

The new section MUST cover four content blocks:

### §10.A — Vocabulary table

Verbatim copy of §2.A.iii's vocabulary table (v1 values + future-extension placeholders). Each row gives: value name, directionality, semantic, circulation-status suffix, `_scrubbed` exclusion-set membership.

The CLAUDE.md / context doc copy is the AUTHORITATIVE quick-reference for code authors; this design doc remains the authoritative ratify source for governance debates. When an addition lands, both files update together in the same PR.

### §10.B — Directionality conventions

Verbatim copy of §2.A's directionality table (per-`relationship_type` read direction + plain-English read pattern). Critical for human + agent readers wiring up crosswalk seed rows — getting the directionality wrong (e.g., interpreting `token_issuer_held` as "address owns token" instead of "token's issuer owns address") leads to mis-classified rows that silently survive PR review.

### §10.C — Governance for adding new values

Codify the PR-time requirements for adding a new `relationship_type` value (verbatim from §2.A.iii "Convention enforcement at PR time" + §8 Q16 governance):

- Directionality declaration (which column is agent, which is subject)
- Plain-English read pattern
- Per-flavor inclusion decision for EVERY existing flavor's IN-list
- Backfill strategy if existing crosswalk rows should reclassify (rare but possible)
- Suffix discipline: `_held`/`_lock`/`_mint`/`_noncirculating` default to excluded; `_circulating` defaults to NOT excluded
- This design doc (`protocol_contracts_unified_design.md`) is the canonical source-of-record for ratify decisions; CLAUDE.md / context doc is the quick-reference mirror

### §10.D — Design thinking (why crosswalk + Option B + `token_*` naming)

A short narrative section (3-5 paragraphs) that captures WHY the design is shaped as it is — saves future contributors from re-litigating settled questions. Topics:

- Why a separate crosswalk vs a column on the dim (per-pair semantics + multi-token addresses)
- Why Option B two-filter vs single-filter (defense-in-depth + dim as validation surface)
- Why `token_*` uniform naming + circulation-status suffix (self-documenting at read time)
- Why `_scrubbed` excludes `token_issuer_held` + `token_bridge_lock` + `token_wrap_mint` but NOT `token_collateral_circulating` (legacy parity — MakerDAO USDC PSM is the load-bearing case)
- Why pegkeeper stays as a valid `contract_type` on `protocol_contracts` (descriptive label distinct from per-pair relationship semantic)

Cite this design doc as the authoritative source for any deeper-dive questions.

### Deliverable

The Phase 1 PR includes the new CLAUDE.md guidance section (or `/context` doc). Reviewer checklist item: confirm the new content is in scope before merging Phase 1.

## §11. Immediate-populate records (Phase 2+ starter set)

The Phase 2 seed-load (§7.2) populates the crosswalk from the existing `gold_protocol_contracts.parent_contract_address` column. Beyond that, the following enumerated rows MUST be present in the seed by Phase 2 OR added in Phase 4 multi-bridge iterative PRs.

This list is the design's PRIMARY USE CASES — the rows whose absence under the current single-parent schema causes wrong-answer behavior in `_scrubbed` supply calculations.

| address | chain | linked_chain | linked_token_address | relationship_type | source_identifier | notes |
|---|---|---|---|---|---|---|
| (all existing `protocol_contracts` rows with `parent_contract_address IS NOT NULL` AND `contract_type IN ('treasury','premint','pegkeeper','bridge')`) | (per dim) | (= chain) | (= parent_contract_address) | `token_issuer_held` (treasury/premint/pegkeeper) OR `token_bridge_lock` (bridge) | `migrated_from_parent_column` | Phase 2 migration baseline; ~hundreds of rows. |
| `0x37305b1cd40574e4c5ce33f8e8306be057fd7341` (MakerDAO USDC PSM) | ethereum | ethereum | `0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48` (USDC) | `token_collateral_circulating` | `makerdao_psm_analytics_provenance` | The load-bearing case. PSM holds USDC as collateral for DAI; analytics-provenance only, NOT exclusion-relevant under `_scrubbed`. Captures today's USDC overshoot discovery as a permanent record. |
| `0x40ec5b33f54e0e8a33a975908c5ba1c14e5bbbdf` (Polygon Matic Bridge) | ethereum | ethereum | `0x6b175474e89094c44da98b954eedeac495271d0f` (DAI) | `token_bridge_lock` | `polygon_bridge_audit_2024` | The 763M DAI row that schema-uniqueness blocked from #4784 — finally representable under the crosswalk schema. |
| `0x40ec5b33f54e0e8a33a975908c5ba1c14e5bbbdf` (Polygon Matic Bridge) | ethereum | ethereum | `0xdac17f958d2ee523a2206206994597c13d831ec7` (USDT) | `token_bridge_lock` | `polygon_bridge_audit_2024` | Multi-token bridge — USDT custody. |
| `0x40ec5b33f54e0e8a33a975908c5ba1c14e5bbbdf` (Polygon Matic Bridge) | ethereum | ethereum | `0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48` (USDC) | `token_bridge_lock` | `polygon_bridge_audit_2024` | Multi-token bridge — USDC custody. |
| Wormhole TokenBridge (multi-token) | ethereum | ethereum | (per held token) | `token_bridge_lock` | `wormhole_registry_v3` | One row per held stablecoin; Phase 4 iterative add. |
| Optimism L1StandardBridge (multi-token) | ethereum | ethereum | (per held token) | `token_bridge_lock` | `optimism_l1bridge_audit` | One row per held stablecoin; Phase 4 iterative add. |
| Arbitrum L1 ERC20 Gateway (multi-token) | ethereum | ethereum | (per held token) | `token_bridge_lock` | `arbitrum_gateway_audit` | One row per held stablecoin; Phase 4 iterative add. |
| Sky DssLitePsm (PR #4792 retag) | ethereum | ethereum | `0x6b175474e89094c44da98b954eedeac495271d0f` (DAI) | `token_issuer_held` | `pr_4792_pegkeeper_retag` | Sky/MakerDAO is DAI's issuer; the DssLitePsm holds DAI as issuer-controlled inventory. Already retagged in `protocol_contracts.contract_type` per PR #4792; crosswalk migration captures the per-pair linkage. |
| Curve crvUSD pegkeepers (PR #4792 retag, 15 rows) | ethereum | ethereum | (crvUSD contract) | `token_issuer_held` | `pr_4792_pegkeeper_retag` | 15 Curve crvUSD pegkeeper contracts identified in PR #4792. Each gets one crosswalk row linking to the crvUSD contract; collectively they represent issuer-controlled crvUSD supply. |

**Format note**: address values shown lowercased per the bronze-layer `LOWER()` normalization convention (§7.1).

**Coverage discipline**: this table is the STARTER SET — additional multi-bridge / third-party-collateral additions land in Phase 4 PRs via seed file edits (one PR per discovered relationship batch). Each row added MUST carry a `source_identifier` documenting provenance.

## §12. 100% call-site audit (Phase 3 hard gate)

Phase 3 (derivation rewrite) is the boundary at which the crosswalk becomes the load-bearing exclusion-decision source. By Phase 3 merge, the grep-audit below MUST return zero hits (or a documented exception list) — any residual reference to `parent_contract_address` or the legacy `contract_type IN Fork-C5` CASE-WHEN pattern is a Phase 3 blocker.

This is also a Phase 5 pre-condition: the column drop in Phase 5 is contingent on zero residual references having survived the Phase 3 audit + the post-Phase-3 soak window.

### Audit commands

Run from the repo root:

```bash
# 1. All reads of protocol_contracts.parent_contract_address
rg --type sql --type yml --type py \
   'parent_contract_address' \
   nextgen_dbt/ dbt/ huntress/ gokustats-back-end/ artemis-stablecoins-v2/ \
   2>/dev/null

# 2. All is_circulating_for_this_token derivation sites
rg --type sql \
   'is_circulating_for_this_token' \
   nextgen_dbt/ dbt/ huntress/ \
   2>/dev/null

# Expected post-Phase-3 sites: ONLY the enriched views that emit the flag
# (vw_evm_address_balances_enriched, plus per-VM equivalents:
#  vw_svm_address_balances_enriched, vw_movevm_address_balances_enriched,
#  vw_nearvm_address_balances_enriched, vw_tvm_address_balances_enriched,
#  vw_xrpl_address_balances_enriched) AND the wide cubes that read the flag.
# NO standalone CASE-WHEN derivations elsewhere.

# 3. All legacy contract_type IN-clause filters with Fork-C5 vocabulary
rg --type sql \
   "contract_type\s+IN\s*\(\s*'(treasury|bridge|pegkeeper|premint)'" \
   nextgen_dbt/ dbt/ huntress/ \
   2>/dev/null

# Expected post-Phase-3: zero hits OUTSIDE the macro-resolved flavor
# IN-lists (e.g., scrubbed_exclusion_contract_types macro). Any
# inline CASE-WHEN or WHERE clause hardcoding the Fork-C5 list is a
# regression — should consume the macro instead.

# 4. Downstream cubes/views that bypass the enriched view + read protocol_contracts directly
rg --type sql \
   'gold_protocol_contracts' \
   nextgen_dbt/models/metrics/ nextgen_dbt/models/quality_hub/ \
   --files-with-matches \
   2>/dev/null

# Expected: only the enriched view + the new vw_protocol_contracts_token_relationships_enriched
# read protocol_contracts directly. Metrics cubes (`agg_*`) and QH comparison
# views (`vw_comparison_*`) should consume the enriched view, NOT the dim.
```

### Expected zero-match outcome

The Phase 3 PR body MUST include the output of all four commands above. The expected state at Phase 3 merge:
- Command 1: zero hits OR a documented exception list (consumers explicitly tagged for post-Phase-3 migration in Phase 5)
- Command 2: only the enriched-view definitions + wide-cube reads of `is_circulating_for_this_token__<flavor>` columns
- Command 3: only macro definitions (`scrubbed_exclusion_contract_types`, etc.); no inline filters
- Command 4: only enriched views; no cubes / QH views reading the dim directly

### Per-VM coverage

The audit MUST cover the per-VM equivalents of `vw_evm_address_balances_enriched`:
- `vw_svm_address_balances_enriched` (Solana)
- `vw_movevm_address_balances_enriched` (Aptos / Sui)
- `vw_nearvm_address_balances_enriched` (NEAR)
- `vw_tvm_address_balances_enriched` (TON)
- `vw_xrpl_address_balances_enriched` (XRPL)

Each per-VM view that derives `is_circulating_for_this_token` MUST adopt the two-filter pattern with the appropriate per-VM `balance` source. The audit captures any per-VM view that lags adoption.

### Reviewer responsibility

The Phase 3 PR reviewer (Bolton + Slydell per §9.A) confirms the audit output is in the PR body before approving merge. The audit is the explicit gate.

## §13. Cross-references

- Wide-cube cutover PR #4785 — single-cube architecture that this design's `is_circulating_for_this_token` flag feeds. No conflict.
- `flavors/scrubbed.md` — canonical `_scrubbed` filter set; `reserve_balance_zeroing` / `reserve_address_exclusion` umbrella subsection. Documents the consumer side of this design.
- `flavors/decisions_log.md` — chronological decisions log; this design's ratify entry will append once Phase 1 ratifies.
- `definitions/supply.md` — supply metric definition with the "legacy chain-asymmetric vs nextgen symmetric" framing. Will need a "Drift expectation" amendment after Phase 4 backfill lands.
- `definitions/tokenholder_count.md` — tokenholder metric; same `reserve_balance_zeroing` mechanism via the wide-cube column.
- `models/dimensions/protocol_contracts/` SCD2 stack — the current dim that evolves under Phase 2.
- `models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv` — current seed; loses `parent_contract_address` column in Phase 5.
- `models/dimensions/protocol_contracts/gold/schema.yml` — current schema; gains the address-uniqueness test in Phase 3 (per iteration #5 Porter ratify; moved earlier from Phase 5).
- `nextgen_dbt/CLAUDE.md` (or sibling `/context` doc) — Phase 1 PR adds the relationship_type vocabulary + directionality + governance + design thinking sections per §10.
