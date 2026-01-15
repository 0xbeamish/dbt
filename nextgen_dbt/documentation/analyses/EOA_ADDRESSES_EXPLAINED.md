# EOA Addresses - What They Are and Why They Matter

**Date:** 2026-01-10

---

## What Are EOA Addresses?

**EOA = Externally Owned Account**

This is a fundamental blockchain concept that distinguishes two types of addresses:

### 1. EOA (Externally Owned Account)
- **Definition**: A wallet controlled by a private key (user wallet)
- **Examples**: MetaMask wallet, Phantom wallet, hardware wallets
- **Characteristics**:
  - Has a private key
  - Can initiate transactions
  - Can sign messages
  - Cannot contain code
  - User-controlled

### 2. Contract Address
- **Definition**: A smart contract deployed on-chain
- **Examples**: Uniswap pool, Aave lending contract, token contract
- **Characteristics**: Has bytecode, no private key, executes code

---

## Why EOA Matters for Stablecoin Metrics

The legacy stablecoin pipeline uses EOA classification to calculate **"P2P transfers"** (peer-to-peer):

- **P2P Transfer**: User wallet → User wallet (both EOAs)
- **Non-P2P Transfer**: Any transfer involving a smart contract (DEX, lending, treasury, etc.)

### Example Use Case:

```sql
-- P2P transfer: Alice sends USDC to Bob (both user wallets)
FROM: 0x123... (EOA - user wallet)
TO: 0x456... (EOA - user wallet)
→ Counted in P2P metrics

-- Non-P2P transfer: User deposits USDC to Uniswap
FROM: 0xabc... (EOA - user wallet)
TO: 0xdef... (Contract - Uniswap pool)
→ NOT counted as P2P
```

---

## How Legacy Stablecoin Pipeline Uses EOA Detection

### For EVM Chains (Exclusion Pattern)

Legacy approach:
```sql
-- P2P transfers = All transfers EXCEPT those involving contracts
SELECT *
FROM stablecoin_transfers
WHERE from_address NOT IN (SELECT contract_address FROM dim_contract_addresses)
  AND to_address NOT IN (SELECT contract_address FROM dim_contract_addresses)
```

**Logic**: "It's P2P if NEITHER side is a contract"
- Assumes most addresses are EOAs (user wallets)
- Excludes the minority that are contracts

### For Non-EVM Chains (Solana, TON, Near)

**Inclusion Pattern** - Maintain explicit EOA lists:

```sql
-- dim_solana_eoa_addresses table contains millions of known user wallets
SELECT *
FROM stablecoin_transfers st
INNER JOIN dim_solana_eoa_addresses eoa_from
    ON st.from_address = eoa_from.address
INNER JOIN dim_solana_eoa_addresses eoa_to
    ON st.to_address = eoa_to.address
-- Only includes transfers where BOTH sides are confirmed EOAs
```

**Why this matters for stablecoins:**

The legacy pipeline creates separate P2P (peer-to-peer) metrics:
- `fact_*_stablecoin_p2p_transfers` - Only EOA-to-EOA transfers
- `stablecoin_metrics_artemis` - Excludes MEV bots, intra-CEX transfers
- `stablecoin_metrics_p2p` - Only peer-to-peer (user-to-user) activity

---

## Why Opposite Patterns? (EVM vs Non-EVM)

### EVM Chains (Exclusion)
- Can easily identify contracts via bytecode inspection
- Contract creation events are trackable in traces
- Assumption: Most addresses are EOAs, few are contracts
- **Trade-off**: New contracts not yet in dimension = false positives (counted as P2P)

### Non-EVM Chains (Inclusion - Solana/TON/Near)
- **Solana**: No clear on-chain distinction between EOAs and program accounts
- **TON/Near**: Different blockchain architecture makes contract detection harder
- Requires maintaining large tables of known EOAs
- **Trade-off**: New EOAs not in table = false negatives (excluded from P2P)

### Size of EOA Tables (from Legacy RFC)

**Question from RFC Q2.5**: "How large are these tables?"
- Estimated: **Millions to billions of addresses**
- Updated incrementally as new wallets transact
- Expensive to join against in queries

---

## Do We Need EOA Classification for NextGen?

### Short Answer: Maybe Not Initially

**Why it might not be needed:**

1. **Protocol contracts dimension already classifies special addresses**:
   - Bridges, treasuries, reserves are explicitly tagged
   - Can identify "special" transfers without full EOA enumeration

2. **Can use negative filtering (EVM pattern)**:
   - Exclude transfers involving known contract types
   - Don't need exhaustive EOA lists for basic filtering

3. **P2P metrics might be superfluous**:
   - If all transfers are tracked with proper classification, can derive P2P metrics later
   - Don't need to materialize separate P2P tables

### When EOA Classification IS Needed:

1. **True P2P metrics required**: User explicitly wants "user-to-user" volume
2. **MEV filtering**: Identifying and excluding bot activity
3. **Address labeling accuracy**: Distinguishing user wallets from unlabeled contracts
4. **Non-EVM chains**: Solana/TON/Near require explicit EOA enumeration

---

## Recommendations for NextGen Stablecoin Pipeline

### Phase 1: Start Without EOA Tables (Recommended)

**Approach**: Use protocol_contracts for classification
```sql
-- Classify transfers by endpoint type
SELECT
    tt.*,
    CASE
        WHEN pc_from.contract_type IS NOT NULL THEN 'from_' || pc_from.contract_type
        ELSE 'from_unknown'
    END as from_classification,
    CASE
        WHEN pc_to.contract_type IS NOT NULL THEN 'to_' || pc_to.contract_type
        ELSE 'to_unknown'
    END as to_classification
FROM fact_evm_token_transfers tt
LEFT JOIN gold_protocol_contracts pc_from
    ON tt.from_address = pc_from.contract_address
    AND tt.artemis_chain_id = pc_from.artemis_chain_id
LEFT JOIN gold_protocol_contracts pc_to
    ON tt.to_address = pc_to.contract_address
    AND tt.artemis_chain_id = pc_to.artemis_chain_id
WHERE pc_token.asset_class = 'stablecoin';

-- "Likely P2P" = Both sides are unknown (not in protocol_contracts)
-- This assumes most unknown addresses are user wallets
```

**Pros**:
- No massive EOA tables to maintain
- Simpler architecture
- Covers most important cases (bridges, treasuries, known protocols)

**Cons**:
- "Unknown" addresses could be contracts or EOAs
- Less precise than explicit EOA enumeration

### Phase 2: Add EOA Detection If Needed

If P2P metrics are critical, add later:
1. Create `dim_evm_contract_addresses` from traces (contract creation events)
2. Use exclusion pattern: `NOT IN (contract_addresses)`
3. For non-EVM: Evaluate if P2P metrics are worth the maintenance burden

---

## Legacy Files Using EOA Classification

From the legacy pipeline evaluation, these files reference EOA dimensions:

### P2P Transfer Macros (8 chains use this pattern):

**File**: `macros/staging/p2p_stablecoin_transfers.sql`

**EVM Chains** (Exclusion):
- Ethereum, Arbitrum, Optimism, Base, Polygon, BSC, Avalanche

**Non-EVM Chains** (Inclusion with `dim_*_eoa_addresses`):
- Solana: `LEFT JOIN dim_solana_eoa_addresses`
- TON: `INNER JOIN dim_ton_eoa_addresses`
- Near: `INNER JOIN dim_near_eoa_addresses`

### Existing EOA Dimension Tables in Legacy:

```
GOLD.DIMENSIONS.dim_solana_eoa_addresses
GOLD.DIMENSIONS.dim_ton_eoa_addresses
GOLD.DIMENSIONS.dim_near_eoa_addresses
```

**Note**: These are NOT in nextgen_dbt and are not planned for migration unless P2P metrics are explicitly required.

---

## Testing Strategy

### If Implementing EOA Classification:

```sql
-- Test 1: Validate EOA counts
SELECT
    chain,
    COUNT(*) as eoa_count
FROM dim_evm_contract_addresses
GROUP BY chain
ORDER BY eoa_count DESC;

-- Test 2: Check for false positives/negatives
-- Compare against known contracts in protocol_contracts
SELECT
    ca.contract_address,
    pc.contract_type
FROM dim_evm_contract_addresses ca
LEFT JOIN gold_protocol_contracts pc
    ON ca.contract_address = pc.contract_address
WHERE pc.contract_type IS NOT NULL;
-- Should have high overlap (contracts should be in both)

-- Test 3: P2P transfer classification
SELECT
    COUNT(*) as total_transfers,
    COUNT(CASE WHEN is_p2p THEN 1 END) as p2p_transfers,
    COUNT(CASE WHEN NOT is_p2p THEN 1 END) as non_p2p_transfers
FROM (
    SELECT
        *,
        (from_address NOT IN (SELECT contract_address FROM dim_contract_addresses)
         AND to_address NOT IN (SELECT contract_address FROM dim_contract_addresses)
        ) as is_p2p
    FROM fact_evm_token_transfers
    WHERE asset_class = 'stablecoin'
        AND block_date = '2024-12-31'
);
```

---

## Key Takeaways

1. **EOA = User wallet** (controlled by private key)
2. **Contract = Smart contract** (has code, no private key)
3. **Legacy uses EOA for P2P metrics** (user-to-user transfers)
4. **Two patterns**: Exclusion (EVM) vs Inclusion (Non-EVM)
5. **NextGen recommendation**: Start without EOA tables, use protocol_contracts classification
6. **Add EOA later** if P2P metrics are explicitly required

---

## Related Documentation

- [WIP_RFC_LEGACY_STABLECOIN_DESIGN_DECISIONS.md](./WIP_RFC_LEGACY_STABLECOIN_DESIGN_DECISIONS.md) - Section Q2.5, Q2.6 discuss EOA detection patterns
- [LEGACY_STABLECOIN_PIPELINE_COMPREHENSIVE_EVALUATION.md](./LEGACY_STABLECOIN_PIPELINE_COMPREHENSIVE_EVALUATION.md) - Job 8: P2P stablecoin transfers
- [DIMENSIONS.md](../overview/DIMENSIONS.md) - Protocol contracts dimension schema

---

**Last Updated:** 2026-01-10
