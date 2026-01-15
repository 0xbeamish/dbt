# EVM Architecture Migration Guide: Multi-Token Gas & Settlement

This guide outlines the schema changes and SQL refactoring required to support Layer 2s (Abstract, Base, Optimism) and Layer 3s where the **Governance/Identity Token** differs from the **Gas Token**.

---

## 1. `dim_chains` Schema Expansion

We are splitting "Chain Identity" from "Gas Utility" and adding topological hierarchy to future-proof the database for Modular Blockchains.

### Core Schema Additions
Add the following columns to your `dim_chains` table:

| Column Name | Type | Description |
| :--- | :--- | :--- |
| **`gas_token_symbol`** | `VARCHAR` | The symbol of the token actually burned for gas (e.g., `ETH` for L2s). |
| **`gas_token_decimals`** | `INTEGER` | The decimals of the gas token (usually `18`). |
| **`gas_token_coingecko_id`** | `VARCHAR` | The CoinGecko ID used to price gas fees (e.g., `ethereum` for L2s). |
| **`settlement_chain_id`** | `VARCHAR` | The Chain ID of the network this chain settles proofs/data to (e.g., `1` for L2s). |

### Recommended "Future-Proofing" Columns
| Column Name | Type | Example | Rationale |
| :--- | :--- | :--- | :--- |
| **`tech_stack`** | `VARCHAR` | `zk-stack` | For grouping ecosystems (OP Superchain, ZK Chains, Orbit). |
| **`da_layer`** | `VARCHAR` | `ethereum` | Distinguishes Rollups (ETH DA) from Validiums (Celestia DA). |
| **`display_name`** | `VARCHAR` | `Abstract` | Clean formatting for dashboards. |
| **`block_explorer_url`** | `VARCHAR` | `https://abscan.org` | For linking transactions in tools. |

### Data Entry Reference
Use this logic to populate the fields. Note the distinction between `coingecko_id` (Identity) and `gas_token_coingecko_id` (Utility).

| chain | chain_id | native_token_symbol (Identity) | coingecko_id (Identity) | gas_token_symbol (Utility) | gas_token_coingecko_id (Utility) | settlement_chain_id | tech_stack |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Ethereum** | `1` | ETH | ethereum | ETH | ethereum | `NULL` | - |
| **Abstract** | `2741` | **ABS** *(TBD)* | **abstract** | **ETH** | **ethereum** | `1` | zk-stack |
| **Base** | `8453` | BASE *(None)* | base | **ETH** | **ethereum** | `1` | op-stack |
| **Arbitrum** | `42161` | ARB | arbitrum | **ETH** | **ethereum** | `1` | arbitrum-nitro |
| **Polygon** | `137` | POL | polygon-ecosystem-token | POL | polygon-ecosystem-token | `1` | polygon-pos |
| **Xai (L3)** | `660279` | XAI | xai-blockchain | **XAI** | xai-blockchain | `42161` | arbitrum-orbit |

---

## 2. SQL Refactor: `fact_evm_native_transfers.sql`

**Goal:** Ensure gas fees and native value transfers are priced using the **Gas Token** (e.g., ETH), even if the chain identity is different (e.g., Abstract).

**Instructions:** Replace your existing `chain_metadata` and `native_prices` CTEs with the code below.

```sql
chain_metadata as (
    -- Get chain metadata for native token address construction and pricing
    -- UPDATED: Now selecting GAS token attributes specifically
    select
        artemis_chain_id,
        legacy_chain_agnostic_id,
        -- Use Gas Token ID for pricing native transfers/gas (e.g. 'ethereum' for Abstract)
        gas_token_coingecko_id as coingecko_id_for_pricing, 
        native_token_contract_address, -- Synthetic address (e.g., 'eip155:1:native')
        -- Map GAS attributes to the columns used downstream
        gas_token_symbol as native_token_symbol,  
        gas_token_decimals as native_token_decimals
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),

-- [KEEP transactions_filtered CTE EXACTLY AS IS]
-- [KEEP native_transfers_from_traces CTE EXACTLY AS IS]
-- [KEEP gas_fees CTE EXACTLY AS IS]
-- [KEEP native_transfers_from_transactions CTE EXACTLY AS IS]

native_prices as (
    -- Cross-chain native token pricing
    -- UPDATED: Joins on the specific GAS token ID 
    select
        p.date,
        c.artemis_chain_id,
        p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c
        -- CRITICAL CHANGE: Join using the gas token ID (Utility), not the chain ID (Identity)
        on p.coingecko_id = c.coingecko_id_for_pricing
    where c.coingecko_id_for_pricing is not null
        and p.date < to_date(sysdate())
),
```

---

## 3. SQL Refactor: `fact_evm_token_transfers.sql`

**Goal:** Ensure we are pricing ecosystem tokens (like "Abstract" token or "Arb" token) using the **Chain Identity**, ignoring the gas token.

**Instructions:** Update the `chain_metadata` and `prices` CTEs to explicitly use the `coingecko_id`.

```sql
chain_metadata as (
    select 
        artemis_chain_id,
        -- Use the Chain Identity ID (e.g., 'abstract') for finding ecosystem tokens
        coingecko_id as chain_ecosystem_id
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),

prices as (
    select 
        p.date,
        c.artemis_chain_id,
        p.contract_address,
        p.decimals,
        p.symbol,
        p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c
        -- Join using the ecosystem ID
        on p.coingecko_id = c.chain_ecosystem_id
),
```

---

## 4. Topology Mapping Example

With the new `settlement_chain_id`, you can now run queries to visualize the chain hierarchy (Layer 1 -> Layer 2 -> Layer 3).

```sql
-- Recursive view of the ecosystem
SELECT 
    child.chain as Chain_Name,
    child.display_name as Display_Name,
    child.chain_type as Layer,
    child.tech_stack,
    child.da_layer,
    coalesce(parent.display_name, parent.chain, 'Ethereum Mainnet') as Settles_To,
    parent.chain_type as Parent_Layer
FROM dim_chains child
LEFT JOIN dim_chains parent 
    ON child.settlement_chain_id = parent.chain_id_number
    AND parent.is_current = true
WHERE child.is_current = true
ORDER BY child.chain_type, child.chain;
```

**Note:** Both `chain_id_number` and `settlement_chain_id` are VARCHAR for consistency and easier topology joins. Both tables should filter to `is_current = true` for current topology.

---

## 5. Data Quality & Validation

### Settlement Chain Referential Integrity

A data test ensures `settlement_chain_id` references a valid chain:

```sql
-- Test: settlement_chain_id must reference valid chain or be NULL
SELECT * FROM dim_chains child
WHERE child.is_current = true
  AND child.settlement_chain_id IS NOT NULL
  AND NOT EXISTS (
    SELECT 1 FROM dim_chains parent
    WHERE parent.chain_id_number::varchar = child.settlement_chain_id
      AND parent.is_current = true
  )
```

This test is implemented in `models/dimensions/chains/gold/tests.yml` and will warn if invalid references are found.

### Future-Proofing Considerations

**✅ Handled:**
- L2/L3 topology (via `settlement_chain_id`)
- Gas token separation (governance vs utility)
- Tech stack grouping (OP Superchain, ZK Chains, Orbit)
- DA layer distinction (Rollups vs Validiums)
- Display names for dashboards
- Block explorer URLs for transaction linking

**🔮 Future Considerations:**
- **Account Abstraction**: May need `account_abstraction_enabled` flag if widespread adoption occurs
- **Multiple Settlement Chains**: Currently single `settlement_chain_id`. If needed, could add `settlement_chain_ids` (ARRAY) later
- **Chain Rebranding**: Handled via SCD2 (historical tracking)
- **Testnet Settlement**: Testnets can have `settlement_chain_id` pointing to testnet L1s (e.g., Sepolia L2 → Sepolia L1)

---

## 6. Summary of Architecture Benefits

1. **Fixed "The L2 Problem":** Abstract gas fees will now correctly show up as ETH prices (~$3000+) instead of $0 or NULL.
2. **Future Proofing:** If Abstract launches a governance token (`ABS`) later, you simply update `native_token_symbol` and `coingecko_id` in `dim_chains`. Your gas pricing logic will remain untouched and stable.
3. **Topology Mapping:** With `settlement_chain_id`, you can now build recursive views of the entire crypto ecosystem (L1 → L2 → L3).
4. **Ecosystem Grouping:** `tech_stack` enables grouping by ecosystem (OP Superchain, ZK Chains, Arbitrum Orbit).
5. **DA Layer Tracking:** `da_layer` distinguishes Rollups (ETH DA) from Validiums (Celestia DA).
6. **User Experience:** `display_name` and `block_explorer_url` improve dashboard and tooling integration.