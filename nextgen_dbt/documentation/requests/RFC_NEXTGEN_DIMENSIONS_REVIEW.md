
## NextGen Dimension Tables Approach

### 1.1: Chains dimension table

**Proposal**: Instead of complex macros and jinja conditionals, manage chain-specific behavior via chain dimension attributes and JOINs

Please review here: `dbt/nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`

or query final, gold-tier dimensions (cleaner than seed):

```sql
SELECT * FROM GOLD.CHAIN_METADATA.chains;
```

Then view how it is utilized in chain processing here (inject standard ID, not a slug):
`nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_events.sql` 

Then later to get pricing data via pre-defined coingecko_id, delineating for the actual token vs. a chain's gas token in either:

Token Transfers: `nextgen_dbt/models/core/evm/fact_evm_token_transfers.sql`
Native Token Transfers: `nextgen_dbt/models/core/evm/fact_evm_native_transfers.sql`

README: `nextgen_dbt/models/dimensions/chains/README.md`

**Questions**:
1. **Thoughts on this chains table structure?**
    - Do the fields make sense?
    - Is there anything that is duplicative?
    - Is there anything from either app-specific reporting or stablecoins that you think we need to define here?
2. **Thoughts on the utilization of the table in the core jobs?**
    - How clear are the operations?
3. **Do you see any gaps based legacy assets like `chain_agnostic_ids`?**
    - Do we need to add additional fields to support migration and allow for some semblance of back compatibility?


### 1.2: Protocols dimension table

**Proposal**: Centralize protocol metadata (names, types, external IDs) in a dimension table instead of hardcoding protocol-specific logic across models.

**This is a proposed replacement for dim_all_apps_gold with enhanced metadata, true IDs, etc.**

Please review here: `dbt/nextgen_dbt/models/dimensions/protocols/seeds/protocols_seed.csv`

or query final, gold-tier dimensions (cleaner than seed):

```sql
SELECT * FROM GOLD.PROTOCOL_METADATA.protocols;
```

Then view how it is utilized to enrich protocol contracts with metadata here:
`nextgen_dbt/models/dimensions/protocol_contracts/bronze/bronze_protocol_contracts.sql`

The protocols dimension provides:
- **Immutable surrogate key** (`artemis_protocol_id`) for FK relationships
- **Natural business key** (`protocol_code`) for human-readable joins
- **Protocol classification** (`protocol_type`, `category_code`, `subcategory_code`)
- **External integrations** (`coingecko_id`, `defillama_protocol_id`)
- **Display metadata** (`protocol_name`, `icon_url`, `description`)
- **SCD Type 2 history** tracking protocol changes over time

Example usage from `bronze_protocol_contracts.sql:34-43`:
```sql
protocols_lookup as (
    select
        protocol_code,
        artemis_protocol_id,
        protocol_name
    from {{ ref("gold_protocols") }}
    where is_current = true
)

-- Later joined to enrich contract data:
inner join protocols_lookup p
    on lower(nullif(pc.protocol, '')) = p.protocol_code
```

README: `nextgen_dbt/models/dimensions/protocols/README.md`

**Questions**:
1. **Thoughts on this protocols table structure?**
    - Does the separation of `protocol_code` (natural key) vs `artemis_protocol_id` (surrogate key) make sense?
    - Are the classification fields (`protocol_type`, `category_code`, `subcategory_code`) sufficient for our stablecoin filtering needs?
    - Any fields missing that you needed for protocol-level logic in the legacy pipeline?

2. **Thoughts on SCD Type 2 history tracking?**
    - The protocols dimension tracks historical changes (effective dates, versions)
    - Do you see value in tracking when protocol metadata changes over time?
    - Are there protocol attributes that change frequently that you'd want to track historically?

3. **External ID integration**:
    - The table includes `coingecko_id` and `defillama_protocol_id` for external data enrichment
    - Are there other external IDs you've needed to reference in stablecoin jobs?

4. **Replacement efficacy**:
    - Is there anything present in DIM_ALL_APPS_GOLD that would not be replaceable by this asset?

### 1.3: Protocol contracts dimension table

**Proposal**: Instead of hardcoded VALUES clauses per chain, use centralized `gold_protocol_contracts` CSV seed that tracks all protocol-associated addresses (tokens, bridges, treasuries, pools, etc.)

**This replaces legacy per-chain stablecoin contract tables (19+ separate tables) and protocol special addresses dimension.**

Please review here: `dbt/nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`

or query final, gold-tier dimensions (cleaner than seed):

```sql
SELECT * FROM GOLD.PROTOCOL_METADATA.protocol_contracts;
```

The protocol_contracts dimension provides:
- **Unified address registry** across all chains (222 stablecoin contracts currently)
- **Three-tier classification** (`contract_type` → `contract_subtype` → `asset_class`)
- **Token metadata** (`token_symbol`, `token_name`, `decimals`)
- **Bridge relationships** (`destination_chain_id`, `bridge_direction`)
- **Parent-child linking** (`parent_contract_address` for bridges → tokens, treasuries → tokens)
- **Treasury/special addresses** (reserves, premints, pegkeepers, fee collectors)
- **Lifecycle tracking** (`is_active`, `deprecated_date`, `replacement_contract_id`)
- **SCD Type 2 history** tracking contract changes over time

Example usage from the comprehensive stablecoin evaluation (PROPOSED):

**Filtering transfers to stablecoins only:**
```sql
-- Simple asset_class filter replaces 9 jobs per chain
SELECT t.*
FROM fact_evm_transfers t
WHERE t.contract_address IN (
    SELECT pc.contract_address
    FROM gold_protocol_contracts pc
    WHERE pc.asset_class = 'stablecoin'
      AND pc.artemis_chain_id = t.artemis_chain_id
      AND pc.is_current = true
);
```

**Enriching balances with token metadata:**
```sql
-- Replaces chain-specific stablecoin_balances macro
SELECT
    ab.date,
    ab.address,
    ab.contract_address,
    sc.token_symbol,
    sc.protocol_name,
    ab.balance_usd as stablecoin_balance_usd,
    ab.artemis_chain_id
FROM agg_evm_address_balances ab
INNER JOIN gold_protocol_contracts sc
    ON ab.contract_address = sc.contract_address
    AND ab.artemis_chain_id = sc.artemis_chain_id
WHERE sc.asset_class = 'stablecoin'
  AND sc.is_current = true;
```

README: `nextgen_dbt/models/dimensions/protocol_contracts/README.md`

**Questions**:

1. **Three-tier classification system**:
    - Does the hierarchy (`contract_type` → `contract_subtype` → `asset_class`) make sense for our use cases?
    - The `asset_class` field is only populated for tokens (NULL for bridges, treasuries, etc.) - is this clear?
    - Are the stablecoin classifications sufficient, or do you need additional subcategories (e.g., fiat-backed vs algorithmic)? See initial thoughts on values per field in the README.

2. **Treasury and special addresses (formerly "premint" and "bridge" addresses)**:
    - Legacy "premint" addresses are now classified as `contract_type = 'treasury'` with `contract_subtype = 'reserve'` - does this mapping capture all our premint use cases?
    - The legacy macros had hardcoded bridge addresses for Ethereum and Tron - are these now tracked via `contract_type = 'bridge'` with appropriate subtypes?
    - Are there other special address types we needed that aren't covered by the current `contract_type` options? A spam of ideas would be helpful.

3. **Parent-child relationships**:
    - The dimension supports `parent_contract_address` linking (e.g., bridges → token contracts, treasuries → tokens)
    - Do you see value in this relationship tracking for stablecoin analysis?
    - Are there other relationship types you'd want to track (e.g., pools → tokens)?
    - I kind of just added this just in case. I don't have a current use case.

4. **Multiple contracts per symbol per chain**:
    - E.g., Kaia has multiple USDC addresses (old/new versions)
    - The dimension uses `is_active` flag + `deprecated_date` + `replacement_contract_id` for versioning
    - Does this approach handle our legacy contract migration use cases?
    - Would you need to query historical contract versions, or only current ones?

5. **Missing fields from VALUES clauses**:
    - The CSV includes: protocol, chain, contract_address, contract_type, contract_subtype, asset_class, token_symbol, token_name, decimals, deployment info, proxy info, parent relationships, bridge fields
    - Comparing to our legacy stablecoin contracts tables - are there any fields I'm missing?
    - Our legacy tables had `coingecko_id` - this is now in the protocols dimension, not protocol_contracts. Is that acceptable or do we need it duplicated here? (We can easily fetch this by our new IDs, I believe)

---

## Example Queries: Using Dimension Tables

### 1.1: Chains Dimension - Getting Chain Metadata

```sql
-- Get all active EVM chains with their identifiers
SELECT
    chain,
    chain_name,
    artemis_chain_id,
    vm_type,
    coingecko_id,
    native_token_symbol,
    native_token_decimals,
    is_testnet,
    is_active
FROM GOLD.CHAIN_METADATA.chains
WHERE vm_type = 'evm'
  AND is_current = true
  AND is_active = true
ORDER BY chain;

-- Result: All production EVM chains (ethereum, kaia, abstract, etc.)
```

```sql
-- Join chain metadata to enrich transaction data
SELECT
    t.transaction_hash,
    t.from_address,
    t.value,
    c.chain_name,
    c.native_token_symbol,
    -- Use chain's coingecko_id for pricing lookup
    c.coingecko_id as pricing_id
FROM GOLD.EVM.fact_evm_transactions t
INNER JOIN GOLD.CHAIN_METADATA.chains c
    ON t.artemis_chain_id = c.artemis_chain_id
WHERE t.block_date >= '2024-01-01'
  AND c.is_current = true
LIMIT 10;
```

---

### 1.2: Protocols Dimension - Getting Protocol Metadata

```sql
-- Get all stablecoin protocols with external IDs
SELECT
    protocol_code,
    protocol_name,
    artemis_protocol_id,
    protocol_type,
    category_code,
    coingecko_id,
    defillama_protocol_id,
    website_url
FROM GOLD.PROTOCOL_METADATA.protocols
WHERE category_code = 'stablecoin'
  AND is_current = true
  AND is_visible = true
ORDER BY protocol_name;

-- Result: Circle, Tether, MakerDAO, etc.
```

```sql
-- SCD Type 2: View historical protocol name changes
SELECT
    protocol_code,
    protocol_name,
    effective_start_ts,
    effective_end_ts,
    is_current,
    change_id
FROM GOLD.PROTOCOL_METADATA.protocols
WHERE protocol_code = 'circle'
ORDER BY effective_start_ts;

-- Shows all historical versions of Circle protocol metadata
```

---

### 1.3: Protocol Contracts - Finding All Stablecoins

```sql
-- Get all stablecoin contracts across all chains
SELECT
    pc.protocol_name,
    pc.chain,
    pc.contract_address,
    pc.token_symbol,
    pc.token_name,
    pc.decimals,
    pc.contract_subtype,
    pc.is_active
FROM GOLD.PROTOCOL_METADATA.protocol_contracts pc
WHERE pc.asset_class = 'stablecoin'
  AND pc.is_current = true
  AND pc.is_active = true
ORDER BY pc.protocol_name, pc.chain;

-- Result: USDC on ethereum, USDT on kaia, etc. (222 contracts)
```

```sql
-- Filter token transfers to stablecoins only
SELECT
    t.block_date,
    t.transaction_hash,
    t.from_address,
    t.to_address,
    t.amount_native,
    t.amount_usd,
    pc.token_symbol,
    pc.protocol_name,
    c.chain_name
FROM GOLD.EVM.fact_evm_token_transfers t
INNER JOIN GOLD.PROTOCOL_METADATA.protocol_contracts pc
    ON t.contract_address = pc.contract_address
    AND t.artemis_chain_id = pc.artemis_chain_id
    AND pc.is_current = true
INNER JOIN GOLD.CHAIN_METADATA.chains c
    ON t.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE pc.asset_class = 'stablecoin'
  AND t.block_date >= '2024-01-01'
LIMIT 100;

-- Replaces 9 jobs per chain × 20 chains = 180 separate stablecoin jobs!
```

---

### 1.4: Three-Tier Classification Examples

```sql
-- Level 1: Find all token contracts (regardless of subtype or asset class)
SELECT
    protocol_name,
    chain,
    token_symbol,
    contract_subtype,
    asset_class
FROM GOLD.PROTOCOL_METADATA.protocol_contracts
WHERE contract_type = 'token'
  AND is_current = true
LIMIT 100;
```

```sql
-- Level 2: Find all ERC-20 tokens (regardless of asset class)
SELECT
    protocol_name,
    chain,
    token_symbol,
    asset_class
FROM GOLD.PROTOCOL_METADATA.protocol_contracts
WHERE contract_subtype = 'erc20'
  AND is_current = true
LIMIT 100;
```

```sql
-- Level 3: Find all governance tokens (regardless of implementation)
SELECT
    protocol_name,
    chain,
    token_symbol,
    contract_subtype
FROM GOLD.PROTOCOL_METADATA.protocol_contracts
WHERE asset_class = 'governance_token'
  AND is_current = true
ORDER BY protocol_name;

-- Result: UNI, AAVE, COMP, MKR, etc.
```

---

### 1.5: Parent-Child Relationships

```sql
-- Find all bridges for USDC with their destinations
SELECT
    bridge.protocol_name,
    bridge.chain as source_chain,
    bridge.contract_address as bridge_address,
    bridge.contract_subtype as bridge_type,
    bridge.destination_chain,
    bridge.bridge_direction,
    token.token_symbol,
    token.contract_address as token_address
FROM GOLD.PROTOCOL_METADATA.protocol_contracts bridge
INNER JOIN GOLD.PROTOCOL_METADATA.protocol_contracts token
    ON bridge.parent_contract_address = token.contract_address
    AND bridge.artemis_chain_id = token.artemis_chain_id
    AND token.is_current = true
WHERE bridge.contract_type = 'bridge'
  AND bridge.is_current = true
  AND token.token_symbol = 'USDC'
ORDER BY bridge.chain, bridge.destination_chain;

-- Shows Wormhole, LayerZero, Circle CCTP bridges for USDC
```

```sql
-- Find all treasury reserves for a specific protocol
SELECT
    treasury.contract_address,
    treasury.contract_subtype,
    treasury.description,
    treasury.chain,
    token.token_symbol,
    token.protocol_name
FROM GOLD.PROTOCOL_METADATA.protocol_contracts treasury
LEFT JOIN GOLD.PROTOCOL_METADATA.protocol_contracts token
    ON treasury.parent_contract_address = token.contract_address
    AND treasury.artemis_chain_id = token.artemis_chain_id
    AND token.is_current = true
WHERE treasury.contract_type = 'treasury'
  AND treasury.protocol_code = 'circle'
  AND treasury.is_current = true
ORDER BY treasury.chain;

-- Shows Circle's reserve addresses (formerly "premint" addresses)
```

---

### 1.6: Multi-Dimension Join - Enriched Transfer Analysis

```sql
-- Complete stablecoin transfer enrichment with all dimension context
SELECT
    t.block_date,
    t.transaction_hash,
    t.from_address,
    t.to_address,
    t.amount_native,
    t.amount_usd,
    -- Protocol contract metadata
    pc.protocol_name,
    pc.token_symbol,
    pc.contract_subtype,
    -- Protocol metadata
    p.protocol_type,
    p.category_code,
    p.coingecko_id as protocol_coingecko_id,
    -- Chain metadata
    c.chain_name,
    c.vm_type,
    c.native_token_symbol
FROM GOLD.EVM.fact_evm_token_transfers t
INNER JOIN GOLD.PROTOCOL_METADATA.protocol_contracts pc
    ON t.contract_address = pc.contract_address
    AND t.artemis_chain_id = pc.artemis_chain_id
    AND pc.is_current = true
INNER JOIN GOLD.PROTOCOL_METADATA.protocols p
    ON pc.artemis_protocol_id = p.artemis_protocol_id
    AND p.is_current = true
INNER JOIN GOLD.CHAIN_METADATA.chains c
    ON t.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE pc.asset_class = 'stablecoin'
  AND t.block_date >= '2024-01-01'
  AND t.amount_usd > 10000  -- Large transfers only
LIMIT 100;

-- Single query replaces legacy macro complexity!
```

---

### 1.7: Version History & Deprecated Contracts

```sql
-- Find deprecated USDC contracts and their replacements
SELECT
    protocol_name,
    chain,
    contract_address,
    token_symbol,
    is_active,
    deprecated_date,
    replacement_contract_id,
    effective_start_ts,
    effective_end_ts
FROM GOLD.PROTOCOL_METADATA.protocol_contracts
WHERE token_symbol = 'USDC'
  AND chain = 'kaia'
ORDER BY effective_start_ts;

-- Shows old/new USDC addresses on Kaia with migration timeline
```

```sql
-- Time-travel query: What contracts were active on a specific date?
SELECT
    protocol_name,
    chain,
    token_symbol,
    contract_address,
    is_active
FROM GOLD.PROTOCOL_METADATA.protocol_contracts
WHERE asset_class = 'stablecoin'
  AND '2023-06-15' BETWEEN effective_start_ts::date AND effective_end_ts::date
ORDER BY protocol_name, chain;

-- Shows the state of stablecoin contracts as of June 15, 2023
```

---