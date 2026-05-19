# Protocol Contracts Dimension

## Overview

The `protocol_contracts` dimension is a comprehensive registry of **all protocol-associated addresses** across all supported blockchain networks. It tracks:

- **Smart contracts:** Deployed code (tokens, pools, routers, bridges, vaults)
- **Treasury addresses:** Protocol reserves, backing, treasuries
- **Special-purpose addresses:** Fee collectors, multisigs, peg-stability mechanisms

This unified dimension replaces:
- Legacy per-chain stablecoin contract tables (one table per chain)
- The standalone protocol special addresses dimension

Coverage spans stablecoin tokens (USD-pegged, FX-pegged, and XAU-backed), bridges, treasuries, pools, routers, vaults, governance, fee collectors, multisigs, and other protocol-associated addresses across all enabled EVM and SVM chains.

---

## Three-Tier Classification System

Protocol contracts use a hierarchical three-tier taxonomy to categorize addresses:

```
Level 1: contract_type (WHAT it is - high level)
    ↓
Level 2: contract_subtype (HOW it's implemented - technical standard)
    ↓
Level 3: asset_class (Economic function - **tokens only**)
```

### Why Three Tiers?

**Different questions, different fields:**

```sql
-- "Give me all stablecoins" (regardless of implementation)
WHERE asset_class = 'stablecoin'

-- "Give me all ERC-20 tokens" (regardless of function)
WHERE contract_subtype = 'erc20'

-- "Give me all tokens" (regardless of anything)
WHERE contract_type = 'token'

-- "Give me all bridges" (regardless of provider)
WHERE contract_type = 'bridge'
```

This hierarchy keeps queries simple while maintaining flexibility.

---

## Level 1: contract_type (WHAT)

Primary classification by purpose and function.

| Type | Description | Token Fields | asset_class | Example Use Cases |
|------|-------------|--------------|-------------|-------------------|
| **`token`** | Token contracts (fungible & non-fungible) | **Yes** | **Yes** | USDC, USDT, UNI, WETH, NFT collections |
| **`bridge`** | Cross-chain bridge contracts | No | No (NULL) | Wormhole, LayerZero, Circle CCTP |
| **`treasury`** | Treasury/reserve/backing addresses | No | No (NULL) | Circle reserves, DAO treasuries, backing addresses |
| **`pool`** | Liquidity pool contracts | No | No (NULL) | Uniswap V3 Pools, Curve Pools, Balancer Pools |
| **`router`** | DEX router contracts | No | No (NULL) | Uniswap Router, SushiSwap Router, 1inch |
| **`vault`** | Vault contracts | No | No (NULL) | Yearn Vaults, ERC-4626 vaults |
| **`lending_pool`** | Lending pool contracts | No | No (NULL) | Aave Pools, Compound cTokens |
| **`staking`** | Staking contracts | No | No (NULL) | Staking pools, reward contracts |
| **`governance`** | Governance contracts | No | No (NULL) | Governor contracts, Timelocks, voting |
| **`factory`** | Factory contracts | No | No (NULL) | Uniswap Factory, create2 factories |
| **`nft`** | NFT collection contracts | Yes (limited) | No (NULL) | CryptoPunks, BAYC, generative art |
| **`fee_collector`** | Fee collection addresses | No | No (NULL) | Protocol revenue, fee recipients |
| **`multisig`** | Multisig wallet contracts | No | No (NULL) | Gnosis Safe, DAO multisigs |
| **`peg_stability_mechanism`** | Peg-stability modules + pegkeepers (umbrella collapses historical `pegkeeper` + `psm` per Option B ratify) | No | No (NULL) | MakerDAO USDC PSM, Sky DssLitePsm, Curve crvUSD pegkeepers, FRAX AMOs |
| **`premint`** | Legacy premint addresses (mint authorities, reserves, operations addresses carried over from legacy stablecoin tables) | No | No (NULL) | Circle USDC mint authority, USDC reserve, USDC operations |
| **`infrastructure`** | Protocol-supporting infrastructure contracts | No | No (NULL) | L2 batch submitters, dispute-game factories, payment routers, lending controllers, price oracles |
| **`other`** | Edge-case contracts that don't fit the categories above | No | No (NULL) | MEV auction contracts, miscellaneous protocol contracts |

**Note:** Only `token` contracts populate `asset_class`. All others are NULL.

---

## Level 2: contract_subtype (HOW)

Technical implementation details and standards.

### Token Subtypes (contract_type='token')
- **`erc20`** - ERC-20 fungible tokens (most common)
- **`erc721`** - ERC-721 NFTs (individual NFTs)
- **`erc1155`** - ERC-1155 multi-tokens (semi-fungible)
- **`spl_token`** - Solana SPL tokens
- **`bep20`** - BSC BEP-20 tokens (ERC-20 compatible)
- **`trc20`** - Tron TRC-20 tokens

### Bridge Subtypes (contract_type='bridge')
- **`canonical_bridge`** - Official protocol bridge
- **`wormhole`** - Wormhole bridge endpoint
- **`layerzero_oft`** - LayerZero Omnichain Fungible Token
- **`circle_cctp`** - Circle Cross-Chain Transfer Protocol
- **`stargate`** - Stargate Finance bridge
- **`across`** - Across Protocol bridge
- **`axelar`** - Axelar bridge
- **`hyperlane`** - Hyperlane bridge
- **`chainlink_ccip`** - Chainlink CCIP

### Treasury Subtypes (contract_type='treasury')
- **`reserve`** - Primary reserve/backing (formerly "premints" in legacy stablecoin tables)
- **`primary_reserve`** - Main reserve address
- **`secondary_reserve`** - Additional reserve address
- **`minter`** - Minting treasury
- **`protocol_owned_liquidity`** - POL addresses (owned liquidity)

### Pool Subtypes (contract_type='pool')
- **`v2_pool`** - Uniswap V2 style pair
- **`v3_pool`** - Uniswap V3 concentrated liquidity
- **`stable_pool`** - Curve stable pool (3pool, etc.)
- **`weighted_pool`** - Balancer weighted pool
- **`meta_pool`** - Curve meta pool

### Router Subtypes (contract_type='router')
- **`v2_router`** - Uniswap V2 style router
- **`v3_router`** - Uniswap V3 style router
- **`aggregator_router`** - 1inch, Paraswap style aggregator
- **`universal_router`** - Uniswap Universal Router

### Fee Collector Subtypes (contract_type='fee_collector')
- **`fee_recipient`** - Primary fee collection address
- **`protocol_revenue`** - Protocol revenue collection
- **`treasury_fee`** - Fees routed to treasury

### Multisig Subtypes (contract_type='multisig')
- **`gnosis_safe`** - Gnosis Safe multisig
- **`timelock`** - Timelock controller
- **`dao_multisig`** - DAO governance multisig

### Peg-Stability-Mechanism Subtypes (contract_type='peg_stability_mechanism')

Vendor implementations of the peg-stability-mechanism umbrella. Each subtype names a specific protocol's PSM/pegkeeper family — the umbrella exists because every implementation shares the same on-chain behavior shape (holds backing for an algorithmic stablecoin; conducts pegkeeping swaps or AMO operations), while the per-vendor mechanism differs in detail.

- **`maker_psm`** - MakerDAO Peg Stability Module contracts (USDC PSM, USDP PSM, GUSD PSM). Hold third-party stablecoins as collateral backing DAI minted via PSM; per-pair `relationship_type` distinguishes "issuer-controlled" (DAI) from "third-party collateral" (USDC, USDP, GUSD).
- **`sky_lite_psm`** - Sky DssLitePsm (post-MakerDAO Endgame Sky rebrand). Holds DAI as part of Sky's issuer-controlled supply.
- **`curve_pegkeeper`** - Curve crvUSD PegKeepers and Controllers. Algorithmic supply-management contracts; mint/burn crvUSD against the LLAMMA stableswap pools to defend the $1 peg.
- **`frax_amo`** - FRAX Algorithmic Market Operations (AMO) contracts. Hold collateral and conduct algorithmic supply ops for FRAX.

NULL is acceptable when the implementing protocol's mechanism doesn't fit an existing subtype label — operators can backfill as new protocols are identified.

---

## Level 3: asset_class (Economic Function)

**Applies ONLY to tokens** (`contract_type='token'`). NULL for all other contract types.

Categorizes tokens by their economic function and purpose:

### Stablecoins
**`stablecoin`** - Tokens designed to track a target peg (fiat, commodity, or algorithmic)
- Examples: USDC, USDT, DAI, FRAX (USD-pegged); EURT, EURS, EURQ (EUR-pegged); PAXG, XAUM, XAUt (XAU/gold-backed)
- Characteristics: Price-stable relative to peg target; often reserve-backed
- Use cases: Payments, trading, value storage, FX exposure, gold exposure
- **Peg target:** captured on the `peg_currency` sub-axis below — USD-pegged is the default; FX- and commodity-backed values use ISO 4217 codes

### Governance Tokens
**`governance_token`** - Protocol governance and voting rights
- Examples: UNI (Uniswap), AAVE, COMP (Compound), MKR (Maker)
- Characteristics: Voting power, protocol parameter control
- Use cases: DAO governance, protocol upgrades

### Liquidity Tokens
**`lp_token`** - Liquidity provider tokens (LP tokens)
- Examples: Uniswap LP, Curve LP, Balancer BPT
- Characteristics: Represent share of liquidity pool
- Use cases: Liquidity provision, yield farming

### Wrapped Assets
**`wrapped_token`** - Wrapped versions of native tokens
- Examples: WETH (Wrapped ETH), WBTC (Wrapped BTC), WAVAX
- Characteristics: ERC-20 wrapper for native gas tokens
- Use cases: DeFi compatibility, cross-chain transfers

### Yield-Bearing Tokens
**`yield_bearing`** - Interest-bearing or rebasing tokens
- Examples: aUSDC (Aave), cDAI (Compound), stETH (Lido)
- Characteristics: Automatically accrue yield
- Use cases: Lending, staking, yield generation

### Real-World Assets (RWA)
**`rwa`** - Tokenized real-world assets that don't track a peg
- Examples: USTB / USCC (Superstate), mBASIS / mEDGE (Midas), nTBILL / nALPHA (Nest Credit)
- Characteristics: Backed by off-chain assets; price floats with NAV rather than tracking a peg
- Use cases: Tokenized credit, structured products, alternative investments
- **Note:** Yield-bearing tokenized treasuries that hold a USD peg (BUIDL, BENJI, USYC, FDIT) carry `asset_class='stablecoin'` + `peg_currency='USD'`, not `asset_class='rwa'`. The split is by peg behavior, not by underlying-asset type.

### Utility Tokens
**`utility_token`** - Protocol utility and access tokens
- Examples: LINK (Chainlink), GRT (The Graph), ENS
- Characteristics: Pay for protocol services
- Use cases: Oracle fees, indexing, naming services

### Speculative & Meme Tokens
**`memecoin`** - Community-driven meme tokens
- Examples: DOGE, SHIB, PEPE
- Characteristics: High volatility, community focus
- Use cases: Speculation, community building

### Synthetic Assets
**`synthetic`** - Synthetic representations of assets
- Examples: sETH, sBTC (Synthetix), UST (Terra historical)
- Characteristics: Track price of underlying asset
- Use cases: Synthetic exposure, derivatives

### Rebasing Tokens
**`rebasing`** - Supply-adjusting rebasing tokens
- Examples: AMPL (Ampleforth), OHM (Olympus)
- Characteristics: Token supply adjusts based on price
- Use cases: Algorithmic stablecoins (experimental)

### Fractionalized NFTs
**`nft_token`** - Fractionalized NFT ownership
- Examples: BAYC fractions, CryptoPunk fractions
- Characteristics: ERC-20 representing NFT share
- Use cases: NFT fractional ownership

### Other
**`other`** - Tokens that don't fit categories above
- Use for edge cases until proper categorization

---

## Stablecoin Sub-Axis: peg_currency

`peg_currency` further classifies `asset_class='stablecoin'` rows by what target the token is pegged to. Populated only on stablecoin rows; NULL on every other `asset_class`.

| Code | Family | Examples |
|------|--------|----------|
| `USD` | Fiat (US dollar; the default for stablecoins) | USDC, USDT, DAI, FRAX, BUIDL, BENJI, USYC, FDIT |
| `EUR`, `GBP`, `JPY`, `AUD`, `BRL`, `IDR`, `MXN`, `CAD`, `CHF`, `ZAR`, `NGN`, `KES`, `GHS`, `KZT`, `TRY`, `SGD`, `RUB`, `AZN`, `PHP` | Fiat (FX-pegged, ISO 4217) | EURT, EURS, EURQ, EURCV, IDRT, BRZ, GYEN, ... |
| `XAU` | Commodity (gold; ISO 4217 commodity code) | PAXG, XAUM, XAUt |

### Why this column exists

- **USD-stablecoin filter.** Most "stablecoin volume" consumers want USD-pegged volume only. `peg_currency='USD'` gives that filter without re-implementing peg knowledge in every consumer.
- **FX-noise isolation.** Non-USD stablecoins are correctly priced via CoinGecko's USD-denominated prices (e.g. EURT × $1.07). Mixing them into headline stablecoin metrics introduces FX-driven noise.
- **Peg-aware depeg detection.** Price-sanity tests target the peg, not USD parity, for non-USD stablecoins.
- **Gold-backed tokens are stablecoins, not RWA.** PAXG / XAUM / XAUt track an XAU peg (gold spot price) rather than NAV-floating like a tokenized credit fund — they belong in the `stablecoin` family with `peg_currency='XAU'`.

### Conventions

- ISO 4217 codes are the standard. Use `XAU` for gold (Bloomberg/forex standard); `GOLD` would fail the `accepted_values` test.
- Every `asset_class='stablecoin'` row is populated with a `peg_currency` value in the seed — never left NULL — so consumers can use `peg_currency IS NOT NULL` interchangeably with `asset_class='stablecoin'`.
- Adding a new code requires updating the `accepted_values` lists in both `silver/schema.yml` and `gold/schema.yml`.

---

## Treasury/Bridge/Peg-Stability-Mechanism Umbrella for Parity Logic

This dim provides the canonical surface for legacy → parity methodology fold-in (per `nextgen_dbt/documentation/metrics/`). The three `contract_type` umbrella values + their subtypes together represent the addresses whose supply is excluded from "circulating" totals and whose transfers are tagged as mint/burn for parity-volume computation.

### Umbrella values (`contract_type`)

Three peer first-class values for parity logic — all already in the existing `contract_type` enum at `gold/schema.yml` (see Level 1 section above):

| Umbrella | Semantic | Consumer treats it as |
|---|---|---|
| `treasury` | Entity-controlled wallet — protocol-owned holding address | reserve-style (excluded from circulating) |
| `bridge` | Cross-chain bridge contract | reserve-style on source chain (locked supply when bridged out) |
| `peg_stability_mechanism` | Peg-stability modules + pegkeepers (umbrella collapses historical `pegkeeper` + `psm` per Option B ratify; vendor specifics live at `contract_subtype`) | reserve-style with active mint/burn behavior |

For parity logic, downstream consumers treat all three uniformly (`contract_type IN ('treasury', 'bridge', 'peg_stability_mechanism', 'premint')`). The schema-level distinction is preserved for analyst-facing semantic fidelity; the consumer collapses the distinction for the parity supply / transfer exclusion.

### Implementation subtypes (`contract_subtype`)

`contract_subtype` captures implementation-specific information per umbrella. Existing enum values per the Level 2 section above:

- **Under `treasury`:** `reserve` / `primary_reserve` / `secondary_reserve` / `minter` / `protocol_owned_liquidity`.
- **Under `bridge`:** `canonical_bridge` / `wormhole` / `layerzero_oft` / `circle_cctp` / `stargate` / `across` / `axelar` / `hyperlane` / `chainlink_ccip`.
- **Under `peg_stability_mechanism`:** `maker_psm` / `sky_lite_psm` / `curve_pegkeeper` / `frax_amo` (see "Peg-Stability-Mechanism Subtypes" section above). NULL acceptable when no existing subtype matches.

When the underlying protocol is known, populate the subtype. NULL is acceptable when unknown — operators can backfill as new protocols are identified.

### `premint` legacy backward-compat

`premint` remains in the `contract_type` enum as a legacy backward-compat value. **Per Chris ratify tg 3556 + 3543 (the schema-near-data principle), new entries should use `'treasury'` + the appropriate `contract_subtype` rather than `'premint'`.** Specifically:

- Tether-style un-released supply → `contract_type='treasury'` + `contract_subtype='reserve'`.
- Protocol minter modules (Ethena MintingV2, USDS minter, etc.) → `contract_type='treasury'` + `contract_subtype='minter'`.

The 16 existing `contract_type='premint'` rows on Solana stay as-is until the Phase 1a Solana sweep reclassifies them (per `nextgen_dbt/documentation/metrics/rollout_playbook.md` §B "Canonical reclassification case"). Consumer predicates include `'premint'` in the umbrella predicate (`IN ('treasury', 'bridge', 'peg_stability_mechanism', 'premint')`) for backward-compat during the transition; once the Solana sweep completes, `'premint'` can be dropped from the predicate in a follow-up PR.

### Consumer flag: `is_circulating`

Downstream views (`vw_evm_token_transfers_enriched.sql` and siblings) expose a per-row flag indicating whether a row's source/destination address is part of the circulating supply universe.

**Naming convention (post-Chris ratify tg 3556):** `is_circulating` — case is positive (TRUE = normal circulating supply; FALSE = excluded for parity logic). Replaces the prior `is_reserve_address` flag which used inverted case.

Predicate shape:

```sql
NOT (
    pc.contract_type IN ('treasury', 'bridge', 'peg_stability_mechanism', 'premint')
    AND pc.contract_address = tt.contract_address  -- matched on (chain, contract_address)
) AS is_circulating
```

Parity cube SQL filters on `is_circulating = TRUE` for supply / transfer_volume computations. Mirrors legacy's CASE-WHEN supply zeroing + transfer mint/burn tagging logic (see `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39` + `macros/stablecoins/agg_chain_stablecoin_transfers.sql:379-425` for the legacy reference; the nextgen consumer expresses the same semantic via the umbrella + `is_circulating` flag).

### See also

- **Per-chain rollout:** `nextgen_dbt/documentation/metrics/rollout_playbook.md` — operational playbook for migrating legacy premint/bridge dim tables into nextgen seed + folding the methodology into the parity cube.
- **Phase 2 audit docs:** `nextgen_dbt/documentation/metrics/` — full multi-lens audit (Bolton Lens 2 nextgen architecture; Peter Lens 1 legacy archaeology; Joanna Lens 3 cross-chain anchor; Samir Lens 4 implementation path).
- **Ratified decisions:** `nextgen_dbt/documentation/metrics/decisions_log.md` — Fork A/B/C/D ratifications (2026-05-14).

---

## Schema

### Primary Key
`artemis_protocol_contract_id` = `artemis_chain_id:contract_address`

Example: `abc123def456:0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48`

### Foreign Keys
- **`artemis_protocol_id`** → `protocols.artemis_protocol_id`
- **`artemis_chain_id`** → `chains.artemis_chain_id` (source chain)
- **`parent_contract_address`** → Self-referential (another contract in this table)
- **`destination_chain_id`** → `chains.artemis_chain_id` (for bridges only)

### Core Fields

```sql
-- ============================================================================
-- IMMUTABLE SURROGATE KEY
-- ============================================================================
artemis_protocol_contract_id VARCHAR,  -- abc123:0xcontract

-- ============================================================================
-- CHAIN DIMENSION
-- ============================================================================
artemis_chain_id VARCHAR,              -- FK to chains
chain VARCHAR,                         -- 'ethereum', 'polygon'
vm_type VARCHAR,                       -- 'evm', 'svm', 'movevm', 'tvm', 'cosmos', 'nearvm', 'xrpl', 'stellar', etc. (see chains/gold/tests.yml accepted_values)

-- ============================================================================
-- CONTRACT NATURAL KEY
-- ============================================================================
contract_address VARCHAR,              -- 0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48

-- ============================================================================
-- PROTOCOL DIMENSION
-- ============================================================================
artemis_protocol_id VARCHAR,           -- FK to protocols
protocol_code VARCHAR,                 -- 'circle', 'uniswap'
protocol_name VARCHAR,                 -- 'Circle', 'Uniswap'

-- ============================================================================
-- THREE-TIER CLASSIFICATION
-- ============================================================================
contract_type VARCHAR,                 -- Level 1: token, bridge, treasury, pool...
contract_subtype VARCHAR,              -- Level 2: erc20, wormhole, reserve...
asset_class VARCHAR,                   -- Level 3: stablecoin, governance_token... (tokens only)
peg_currency VARCHAR,                  -- Level 3 sub-axis (stablecoin only): ISO 4217 fiat code (USD/EUR/GBP/...) or commodity code (XAU). NULL when asset_class != 'stablecoin'.
description VARCHAR,                   -- Human-readable description

-- ============================================================================
-- PARENT-CHILD RELATIONSHIPS
-- ============================================================================
parent_contract_address VARCHAR,       -- Reference to parent contract (e.g., bridge → token)

-- ============================================================================
-- BRIDGE-SPECIFIC FIELDS (NULL for non-bridges)
-- ============================================================================
destination_chain_id VARCHAR,          -- FK to chains (destination)
destination_chain VARCHAR,             -- 'polygon', 'arbitrum'
destination_vm_type VARCHAR,           -- 'evm'
bridge_direction VARCHAR,              -- 'inbound', 'outbound', 'bidirectional'

-- ============================================================================
-- TOKEN-SPECIFIC FIELDS (populated for tokens, NULL for others)
-- ============================================================================
token_symbol VARCHAR,                  -- 'USDC', 'WETH'
token_name VARCHAR,                    -- 'USD Coin', 'Wrapped Ether'
decimals NUMBER,                       -- 6, 18

-- ============================================================================
-- DEPLOYMENT INFORMATION
-- ============================================================================
deployment_block NUMBER,
deployment_date DATE,
deployment_tx_hash VARCHAR,
deployer_address VARCHAR,

-- ============================================================================
-- CONTRACT METADATA
-- ============================================================================
is_proxy BOOLEAN,
implementation_address VARCHAR,        -- For proxy contracts

-- ============================================================================
-- STATUS FIELDS
-- ============================================================================
is_active BOOLEAN,
deprecated_date DATE,
replacement_contract_id VARCHAR,       -- References artemis_protocol_contract_id

-- ============================================================================
-- SCD TYPE 2 FIELDS
-- ============================================================================
effective_start_ts TIMESTAMP,
effective_end_ts TIMESTAMP,
is_current BOOLEAN,

-- ============================================================================
-- AUDIT METADATA
-- ============================================================================
source_system VARCHAR,
source_identifier VARCHAR,
first_observed_run_id VARCHAR,
ingested_at TIMESTAMP,
updated_at TIMESTAMP,

-- ============================================================================
-- TECHNICAL FIELDS
-- ============================================================================
change_id VARCHAR,
protocol_contract_sk VARCHAR,          -- Version-specific surrogate key
attribute_hash VARCHAR
```

---

## Parent-Child Relationships

Contracts can reference other contracts via `parent_contract_address`. This enables tracking of relationships like:

### Use Case 1: Bridge → Token

**Scenario:** Wormhole bridge addresses reference their underlying token

```sql
-- Parent (Token)
artemis_protocol_contract_id: abc123:0xa0b8...  (USDC on Ethereum)
contract_address: 0xa0b8...
contract_type: token
asset_class: stablecoin
parent_contract_address: NULL

-- Child (Bridge)
artemis_protocol_contract_id: def456:0x3ee1...  (Wormhole USDC Bridge)
contract_address: 0x3ee1...
contract_type: bridge
contract_subtype: wormhole
parent_contract_address: 0xa0b8...  ← References parent token
destination_chain_id: xyz789  (Polygon)
bridge_direction: bidirectional
```

**Query:** Find all bridges for a specific token
```sql
SELECT
    bridge.contract_address as bridge_address,
    bridge.contract_subtype as bridge_type,
    bridge.destination_chain,
    token.token_symbol
FROM protocol_contracts bridge
INNER JOIN protocol_contracts token
    ON bridge.parent_contract_address = token.contract_address
    AND token.is_current = true
WHERE bridge.contract_type = 'bridge'
  AND bridge.is_current = true
  AND token.token_symbol = 'USDC';
```

### Use Case 2: Treasury → Token

**Scenario:** Treasury reserve addresses reference the token they back

```sql
-- Parent (Token)
contract_address: 0xa0b8...  (USDC)
contract_type: token
asset_class: stablecoin
parent_contract_address: NULL

-- Child (Treasury)
contract_address: 0x55fe...  (Circle Reserve)
contract_type: treasury
contract_subtype: reserve
parent_contract_address: 0xa0b8...  ← References USDC token
```

**Query:** Find all treasuries for a protocol
```sql
SELECT
    treasury.contract_address,
    treasury.contract_subtype,
    treasury.description,
    token.token_symbol
FROM protocol_contracts treasury
LEFT JOIN protocol_contracts token
    ON treasury.parent_contract_address = token.contract_address
    AND token.is_current = true
WHERE treasury.contract_type = 'treasury'
  AND treasury.artemis_protocol_id = 'circle'
  AND treasury.is_current = true;
```

### Use Case 3: Pool → Token(s)

**Scenario:** Liquidity pools can reference their underlying tokens

```sql
-- For future: Could track pool tokens via parent_contract_address
-- Or create separate pool_tokens junction table
```

---

## Bridge-Specific Fields

When `contract_type = 'bridge'`, additional fields track cross-chain capabilities:

### destination_chain_id
FK to `chains.artemis_chain_id` - The destination chain this bridge connects to.

**Example:** Wormhole Ethereum → Polygon bridge
- `artemis_chain_id`: abc123 (Ethereum)
- `destination_chain_id`: def456 (Polygon)

### destination_chain & destination_vm_type
Human-readable destination chain info (denormalized for convenience).

### bridge_direction
Indicates transfer direction:
- **`inbound`** - Only receives from destination chain
- **`outbound`** - Only sends to destination chain
- **`bidirectional`** - Both sends and receives (most common)

**NULL for all non-bridge contracts.**

### Query Example: Find All Bridges

```sql
SELECT
    protocol_name,
    chain as source_chain,
    destination_chain,
    contract_address,
    contract_subtype as bridge_type,
    bridge_direction
FROM protocol_contracts
WHERE contract_type = 'bridge'
  AND is_current = true
ORDER BY protocol_name, source_chain, destination_chain;
```

---

## Data Flow

### Natural Key Pattern

**Seeds store human-readable keys** → **BRONZE generates surrogate keys via JOIN**

```
Seeds (CSV):
  protocol: 'circle'
  chain: 'ethereum'
  vm_type: 'evm'
  contract_address: '0xa0b8...'
  contract_type: 'token'
  asset_class: 'stablecoin'

      ↓ JOIN in BRONZE to chains dimension

Generated:
  artemis_chain_id: 'abc123...' (from chains)
  artemis_protocol_contract_id: 'abc123...:0xa0b8...'

      ↓ JOIN in BRONZE to protocols dimension

Generated:
  artemis_protocol_id: 'def456...' (from protocols)
  protocol_name: 'Circle'
```

### Why This Pattern?

1. ✅ **Single source of truth** - IDs come from authoritative dimensions
2. ✅ **Human-readable seeds** - Easy to add/maintain contracts in CSV
3. ✅ **Automatic validation** - JOIN fails if chain/protocol doesn't exist
4. ✅ **No drift** - If ID formula changes, all contracts update automatically
5. ✅ **Denormalization** - protocol_name populated for query convenience

### Pipeline Layers

```
protocol_contracts_seed.csv
  ↓ (view with type casting)
raw_protocol_contracts
  ↓ (JOIN to chains + protocols → generate all IDs + denormalize)
bronze_protocol_contracts
  ↓ (SCD Type 2 change detection with attribute_hash)
silver_protocol_contracts
  ↓ (publish to gold)
protocol_contracts (GOLD)
```

---

## Usage Examples

### Find All Stablecoins (Regardless of Implementation)

```sql
SELECT
    protocol_name,
    chain,
    contract_address,
    token_symbol,
    decimals,
    contract_subtype
FROM {{ ref('gold_protocol_contracts') }}
WHERE asset_class = 'stablecoin'
  AND is_current = true
ORDER BY protocol_name, chain;
```

### Find All Treasury Reserves for Circle

```sql
SELECT
    chain,
    contract_address,
    contract_subtype,
    description,
    parent_contract_address
FROM {{ ref('gold_protocol_contracts') }}
WHERE protocol_code = 'circle'
  AND contract_type = 'treasury'
  AND is_current = true
ORDER BY chain;
```

### Find All Bridges Connecting Ethereum to Polygon

```sql
SELECT
    protocol_name,
    contract_address,
    contract_subtype as bridge_type,
    bridge_direction
FROM {{ ref('gold_protocol_contracts') }}
WHERE contract_type = 'bridge'
  AND chain = 'ethereum'
  AND destination_chain = 'polygon'
  AND is_current = true
ORDER BY protocol_name;
```

### Find All Governance Tokens

```sql
SELECT
    protocol_name,
    chain,
    token_symbol,
    token_name,
    contract_address
FROM {{ ref('gold_protocol_contracts') }}
WHERE asset_class = 'governance_token'
  AND is_current = true
ORDER BY protocol_name;
```

### Find All Proxy Contracts with Implementation Changes

```sql
-- Find contracts where implementation changed
SELECT
    protocol_name,
    chain,
    contract_address,
    effective_start_ts,
    effective_end_ts,
    implementation_address,
    is_current
FROM {{ ref('gold_protocol_contracts') }}
WHERE is_proxy = true
  AND contract_address = '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48'  -- USDC
ORDER BY effective_start_ts;
```

### Aggregate Contracts by Protocol

```sql
SELECT
    protocol_name,
    COUNT(DISTINCT chain) as chain_count,
    COUNT(DISTINCT CASE WHEN contract_type = 'token' THEN contract_address END) as token_count,
    COUNT(DISTINCT CASE WHEN contract_type = 'bridge' THEN contract_address END) as bridge_count,
    COUNT(DISTINCT CASE WHEN contract_type = 'treasury' THEN contract_address END) as treasury_count
FROM {{ ref('gold_protocol_contracts') }}
WHERE is_current = true
GROUP BY protocol_name
ORDER BY token_count DESC;
```

---

## SCD Type 2 Tracking

All contracts tracked with full historical versions:

- **`effective_start_ts`** - When this version became active
- **`effective_end_ts`** - When this version stopped being active (9999-12-31 for current)
- **`is_current`** - Boolean flag (true = current version)
- **`attribute_hash`** - MD5 hash for change detection

### What Triggers New Versions?

Changes to any mutable field create a new version:
- Protocol metadata changes (protocol_name)
- Classification changes (contract_type, asset_class, peg_currency)
- Token metadata changes (token_symbol, decimals)
- Proxy implementation upgrades
- Status changes (is_active, deprecated_date)
- Bridge configuration changes

`peg_currency` is part of `attribute_hash` in `silver_protocol_contracts`, so reclassifying a contract from one peg to another (or from `rwa` → `stablecoin` with a peg, etc.) closes the prior SCD2 version and writes a new `is_current=true` row.

### Use Cases

1. **Track proxy upgrades:**
```sql
SELECT
    contract_address,
    effective_start_ts,
    implementation_address,
    is_current
FROM protocol_contracts
WHERE contract_address = '0xa0b8...'
ORDER BY effective_start_ts;
```

2. **Time-travel queries:**
```sql
-- What was the state on 2024-01-01?
SELECT *
FROM protocol_contracts
WHERE '2024-01-01' BETWEEN effective_start_ts::date AND effective_end_ts::date;
```

3. **Audit changes:**
```sql
-- See all versions of a contract
SELECT
    effective_start_ts,
    effective_end_ts,
    is_current,
    token_symbol,
    decimals,
    is_active
FROM protocol_contracts
WHERE contract_address = '0xa0b8...'
ORDER BY effective_start_ts;
```

---

## Validation Rules

### Constraints
1. `contract_address` must be lowercase
2. `artemis_chain_id` must exist in chains dimension
3. `artemis_protocol_id` must exist in protocols dimension
4. `contract_type` must be from approved list
5. If `contract_type = 'token'`, recommend populating token fields and asset_class
6. If `contract_type = 'bridge'`, recommend populating destination fields
7. `bridge_direction` only valid when `contract_type = 'bridge'`

### Data Quality Tests

See `schema.yml` in each layer for comprehensive dbt tests:
- FK relationships (chains, protocols, parent_contract_address)
- Accepted values (contract_type, bridge_direction, peg_currency)
- Not null constraints
- Unique constraints
- Address lowercase validation
- Conditional constraints (bridge fields only for bridges)
- **Seed-to-protocol coverage** (`tests/dimensions/protocol_contracts/test_protocol_contracts_seed_protocol_code_coverage.sql`, severity=error): every `protocol_code` referenced in `protocol_contracts_seed.csv` must have a matching row in `protocols_seed.csv`. `bronze_protocol_contracts` INNER-JOINs to `gold_protocols` on `protocol_code`, so an unregistered `protocol_code` would be silently dropped at bronze with zero downstream rows and no warning. This test promotes that silent drop to a hard test failure.

---

## Adding New Contracts

### 1. Add to Seed File

Edit `seeds/protocol_contracts_seed.csv`:

```csv
protocol_code,chain,vm_type,contract_address,contract_type,contract_subtype,asset_class,peg_currency,token_symbol,token_name,decimals,deployment_block,deployment_date,deployment_tx_hash,deployer_address,description,parent_contract_address,destination_chain_id,destination_chain,destination_vm_type,bridge_direction,is_proxy,implementation_address,is_active,deprecated_date,replacement_contract_id,source_system,source_identifier,first_observed_run_id

# Token Example
uniswap,ethereum,evm,0x1f9840a85d5af5bf1d1762f925bdaddc4201f984,token,erc20,governance_token,,UNI,Uniswap,18,,,,,Uniswap governance token,,,,,,false,,true,,,manual,manual_001,

# Bridge Example
wormhole,ethereum,evm,0x3ee18b2214aff97000d974cf647e7c347e8fa585,bridge,wormhole,,,,,,,,,,Wormhole USDC Bridge,0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48,,polygon,evm,bidirectional,false,,true,,,manual,manual_002,

# Treasury Example
circle,ethereum,evm,0x55fe002aeff02f77364de339a1292923a15844b8,treasury,reserve,,,,,,,,,,Circle USDC Reserve,0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48,,,,,false,,true,,,manual,manual_003,
```

### 2. Load Seed

```bash
dbt seed --select protocol_contracts_seed --full-refresh
```

### 3. Run Pipeline

```bash
dbt run --select protocol_contracts+ --full-refresh
```

---

## Migration from Legacy Systems

### Stablecoin Contracts Migration (Complete)

**Legacy:** Per-chain `fact_<chain>_stablecoin_contracts` tables (one per chain)
**New:** Single unified `protocol_contracts` table

### Protocol Special Addresses Migration (Complete)

**Legacy:** Separate `protocol_special_addresses` dimension
**New:** Merged into `protocol_contracts`

**Mapping:**
- `special_address` → `contract_address`
- `relationship_type` → `contract_type`
- `relationship_subtype` → `contract_subtype`
- `primary_contract_address` → `parent_contract_address`
- Bridge fields → Same names (destination_chain_id, etc.)

**Benefits of Unified Table:**
1. ✅ Single table for all protocol addresses
2. ✅ No UNION queries needed
3. ✅ Clear three-tier taxonomy
4. ✅ Half the maintenance burden
5. ✅ Better user experience

---

## Files

```
protocol_contracts/
├── README.md (this file)
├── seeds/
│   ├── protocol_contracts_seed.csv
│   └── schema.yml
├── raw/
│   ├── raw_protocol_contracts.sql (type casting view)
│   └── schema.yml
├── bronze/
│   ├── bronze_protocol_contracts.sql (JOIN to chains + protocols)
│   └── schema.yml
├── silver/
│   ├── silver_protocol_contracts.sql (SCD Type 2)
│   └── schema.yml
└── gold/
    ├── gold_protocol_contracts.sql (published dimension)
    └── schema.yml
```

---

## References

### Documentation
- **Phase 3 Summary:** `/documentation/analyses/PROTOCOL_DIMENSIONS_PHASE_3_SUMMARY.md`
- **Special Addresses Evaluation:** `/documentation/analyses/PROTOCOL_SPECIAL_ADDRESSES_EVALUATION.md`
- **Schema Specification:** `/documentation/plans/PROTOCOL_DIMENSIONS_SCHEMA_SPECIFICATION.md`
- **Extraction Script:** `/dbt_scripts/extract_stablecoin_contracts.py`

### Roadmap

#### Performance Optimizations
1. **Add Clustering Keys** (Medium Priority)
   - Recommended: `CLUSTER BY (protocol_code, chain, contract_type, is_current)`
   - Impact: Improved query performance on large scans and JOINs
   - Estimated benefit: 30-50% query time reduction on filtered queries

2. **Optimize Incremental Logic** (Low Priority - Future Enhancement)
   - Current: `existing_rows` CTE pulls entire silver table with no WHERE clause
   - Optimization: Filter to only affected contracts in incremental mode
   - Impact: Performance improvement when table grows beyond 10,000 rows
   - Example:
     ```sql
     existing_rows as (
         select * from {{ this }}
         where artemis_protocol_contract_id in (
             select distinct artemis_protocol_contract_id from new_rows
         )
     )
     ```

#### Data Quality Enhancements
3. **Address Format Validation** (Low Priority - Future Enhancement)
   - Add validation for contract addresses by chain type:
     - EVM: `0x` + 40 hex characters
     - Solana: Base58, 32-44 characters
     - Stellar: 56 characters starting with G
   - Impact: Catches invalid addresses early, prevents downstream issues
   - Implementation: Bronze layer validation with regex patterns

4. **Create SCD2 Macro for Far Future Date** (Low Priority - Code Quality)
   - Replace magic number `to_timestamp_ntz('9999-12-31')` with reusable macro
   - Create: `macros/scd2_far_future_date.sql`
   - Impact: Consistency across all SCD Type 2 dimensions
   - Example:
     ```sql
     {% macro scd2_far_future_date() %}
         to_timestamp_ntz('9999-12-31')
     {% endmacro %}
     ```

### Related Dimensions
- **Parent Dimension:** `protocols`
- **Referenced Dimension:** `chains` (via `gold_chains_metadata`)

**Maintained By:** Data Engineering Team
