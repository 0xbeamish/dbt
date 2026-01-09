# Request for Comment: Legacy Stablecoin Pipeline Design Decisions

**Subject**: Understanding Design of Legacy Stablecoin Architecture
**Date**: 2026-01-07

---

## Executive Summary

### Context

As part of the NextGen DBT migration effort, I have completed a comprehensive evaluation of the legacy stablecoin pipeline architecture. The evaluation document (`LEGACY_STABLECOIN_PIPELINE_COMPREHENSIVE_EVALUATION.md`) identifies **9 distinct jobs per chain** replicated across **~20 chains**, utilizing **8 macros with 47+ chain-specific conditional branches**, totaling **~3,350 lines of code**.

### Purpose

**Transition knowledge to team before exit** 

We need to understand past design decisions, chain-specific nuances, edge cases, common pitfalls, and anything I should preserve in future architecture. Additionally, is there anything you would choose to do with a clean slate?

### What I'm Asking

Please review the questions below and provide context on design decisions, especially:
- Historical reasons for architectural choices
- Chain-specific quirks that drove conditional logic
- Edge cases and gotchas you discovered
- Feedback on the NextGen dimension table approach (as a sanity check)

---

## Background: NextGen Migration Context

### What I'm Building

The NextGen architecture uses:
1. **Dimension Tables**: `gold_protocol_contracts` (`GOLD.PROTOCOL_METADATA.PROTOCOL_CONTRACTS`) with `asset_class='stablecoin'` for classification
2. **Chain Layers**: Chain-specific logic pushed to Bronze/Silver layers (not macros)
3. **Unified Core Tables**: `fact_evm_token_transfers`, `agg_evm_address_balances` (generic for all tokens)
4. **Filtering Pattern**: JOIN to dimensions instead of hardcoded VALUES clauses

### What I Found

The stablecoin pipeline includes:
- **9 jobs per chain**: contracts, transfers, contract discovery, P2P, balances, 3 metrics tables, combined metrics
- **8 macros**: Totaling 1,550 lines with extensive chain-specific logic
- **47+ conditional branches**: Handling chain-specific nuances for mint/burn detection, source tables, premint addresses, bridge addresses, etc.

### My Questions

---

## Section 1: Overall Architecture Questions

### Q1.1: What were the biggest original reasons for delineation into a Stablecoin-specific pipeline? 

For example, we have address_balances and token_transfers. What was missing from these that required late enrichment?

**Your Input**:
```




```

### Q1.2: Off the top of your head, what would be the biggest hurdles to deleting the stablecoin pipeline and using core, combined assets (the superset including all stablecoin information) to directly calculate metrics?

**Your Input**:
```


```

### Q1.3: Why the split into 3 metrics tables into the ultimate recombination? Would you choose this again or do something else?

**Your Input**:
```


```

---

## Section 2: Chain-Specific Logic Deep Dive

### Q2.1: Mint/Burn Detection Patterns (14 Different Approaches!)

**Observation**: The `agg_chain_stablecoin_transfers` macro has 14 different patterns for detecting mints/burns across chains.

**Standard EVM** (Monad, Arbitrum, Optimism, etc.):
```sql
is_mint = from_address = '0x0000000000000000000000000000000000000000'
is_burn = to_address = '0x0000000000000000000000000000000000000000'
```

**But then...**

#### Q2.1.1: Ripple (Line 7)
```sql
is_mint = from_address = contract_address AND to_address != contract_address
is_burn = to_address = contract_address AND from_address != contract_address
```
**Question**: Why does Ripple treat the contract address as the null address? Is this how XRP Ledger handles token issuance? Any gotchas here?

**Your Input**:
```
[Ripple mint/burn context]
```

---

#### Q2.1.2: Stellar (Line 40)
```sql
is_mint = event_type = 'mint'
is_burn = event_type = 'burn'
```
**Question**: Why does Stellar have explicit mint/burn event types while EVM uses zero address? Is this Stellar-specific, or is the data provider (Flipside?) surfacing this differently?

**Your Input**:
```
[Stellar event type context]
```

---

#### Q2.1.3: Tron (Lines 72-121)
```sql
is_mint = from_address = 'T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'
       OR from_address IN (premint_addresses)
       OR from_address IN (bridge_addresses)
```
**Questions**:
1. Why does Tron use `T9yD...` instead of `0x00...00`? Is this the Tron burn address standard?
2. Why both premint AND bridge address tables? What's the distinction?
3. Any other Tron-specific addresses we should know about?

**Your Input**:
```
[Tron addressing context]
```

---

#### Q2.1.4: Solana (Lines 165-289) - 3-Way UNION! (in `agg_chain_stablecoin_transfers`)
```sql
CASE 1: Mints from fact_token_mint_actions
CASE 2: Burns from fact_token_burn_actions
CASE 3: Transfers between premint/non-premint (quasi-mints/burns)
```
**Questions**:
1. Why does Solana need separate mint/burn action tables? Is this a Solana blockchain design or Flipside schema choice?
2. What are "quasi-mints/burns" (Case 3)? Why are transfers from premint addresses considered mints?
3. The comment says "Prior to 2023, volumes data not high fidelity enough to report" - what changed in 2023?
4. If you had to try to think of way to move support for this upstream close to chain-specific processing, what would be your suggestion or things to try?

**Your Input**:
```
[Solana processing context]
```

---

#### Q2.1.5: Ethereum - USDT Special Case (Lines 356-461)
```sql
is_mint = from_address = '0x00...00'
       OR event_name = 'Issue'
       OR from_address IN (premint_addresses)
       OR from_address IN (bridge_addresses)

is_burn = to_address = '0x00...00'
       OR event_name = 'Redeem'
       OR to_address IN (premint_addresses)
       OR to_address IN (bridge_addresses)
```
**Questions**:
1. ~~**USDT Issue/Redeem events**: Why doesn't USDT follow ERC-20 standard? Historical decision by Tether?~~ **CHRIS NOTE: I ACTUALLY HAVE SOLD THIS UPSTREAM**
2. **Premint addresses**: What are these? Are they custodial addresses where tokens are "pre-minted" before circulation? 
3. **Bridge addresses**: Ethereum has both premint AND bridge logic. Why is Ethereum special?
4. The code checks for bridge mint/burn separately—are these cross-chain bridge transactions that should be counted as supply changes?
5. **CHRIS NOTE: Please take a look at how I have handled USDT on Ethereum upstream in `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql`

```sql
select
    *,
    -- Compute is_token_transfer using event_name (cleaner than hardcoded topic hashes)
    -- Includes standard ERC-20 Transfer events (with data check) and USDT Issue/Redeem events
    --
    -- TODO/FUTURE: This conditional logic could be handled by an enhanced dim_events table
    --   that standardizes token transfer detection across EVM (and eventually all VMs).
    --   The dimension table could include flags like is_token_transfer, requires_data_check, etc.
    --   This would centralize the logic and make it easier to maintain as new event types are discovered.
    --   This would mean just bringing in this flag in the prior step via join instead of doing it here.
    (
        (event_name = 'Transfer' and data != '0x')  -- Standard Transfer events (filter out empty data)
        or event_name in ('Issue', 'Redeem')  -- USDT Issue/Redeem events (non-standard mint/burn)
    ) as is_token_transfer
from filtered_decoded_events
```

and then `nextgen_dbt/models/core/evm/fact_evm_token_transfers.sql`

```sql
'token' as transfer_type,  -- Standardized transfer type for union compatibility
    -- Mint/Burn flags (only relevant for token transfers)
    -- Mint: Issue event OR Transfer from zero address (standard ERC-20 mint)
    -- Burn: Redeem event OR Transfer to zero address (standard ERC-20 burn)
    --
    -- TODO/FUTURE: This conditional logic could be handled by an enhanced dim_events table
    --   that standardizes mint/burn detection across EVM (and eventually all VMs).
    --   The dimension table could include flags like is_mint_event, is_burn_event,
    --   mint_address_pattern, burn_address_pattern, etc. This would centralize the logic
    --   and make it easier to maintain as new event types are discovered.
    (
        tt.event_name = 'Issue'  -- USDT Issue event (non-standard mint)
        or lower(tt.from_address_raw) = lower('0x0000000000000000000000000000000000000000')  -- Standard ERC-20 mint
    ) as is_mint,
    (
        tt.event_name = 'Redeem'  -- USDT Redeem event (non-standard burn)
        or lower(tt.to_address_raw) = lower('0x0000000000000000000000000000000000000000')  -- Standard ERC-20 burn
    ) as is_burn,
    tt.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    tt.vm_type,
    tt.source_system,
    tt.ingested_at,
    tt.source_row_hash as upstream_source_row_hash,  -- Preserve upstream hash for lineage
```

**Your Input**:
```
[USDT/Ethereum special case context]
```

---

### Q2.2: Premint Address Tables - What Are They?

**Observation**: Multiple chains reference `fact_{chain}_stablecoin_premint_addresses`:
- Ethereum (both premint and bridge)
- Tron (both premint and bridge)
- TON
- Solana
- Celo, Kaia, Aptos, etc.

**Questions**:
1. **What is a "premint address"?**
   - Are these addresses controlled by stablecoin issuers (like Circle, Tether)?
   - Are they custodial wallets where tokens are created before being "released"?
   - Why do some chains need these and others don't?

2. **How were these discovered?**
   - Did stablecoin issuers provide these addresses?
   - Did you find them through blockchain analysis?
   - Are they documented anywhere publicly?

3. **Why are they important for supply calculations?**
   - Do transfers from premint addresses count as mints even without zero address?
   - Is this because tokens are technically "created" earlier but only "issued" when they leave premint?

4. **Maintenance burden**:
   - How often do new premint addresses appear?
   - Is there a process for discovering them, or do you wait for metrics to look wrong?

5. **Next Gen**:
   - Where is the optimal location to inject pre-mint information? If we have a table of contract addresses across all chains with a pre-mint flag, how could we use this at the core-level (after chain combination)?

**Your Input**:
```
[Premint address context - this is one of my biggest knowledge gaps]
```

---

### Q2.3: Bridge Address Tables (Ethereum & Tron Only)

**Observation**: Only Ethereum and Tron have `fact_{chain}_stablecoin_bridge_addresses` tables, with separate `is_bridge_mint` and `is_bridge_burn` flags.

**Questions**:
1. **What are bridge addresses?**
   - Are these cross-chain bridge contracts (like Wormhole, Multichain)?
   - Why separate from regular mints/burns?

2. **Why only Ethereum and Tron?**
   - Do we just not have information pertaining to bridging for other chains?

3. **Bridge mint vs regular mint**:
   - How should bridge mints be counted in supply metrics?
   - Are they true supply changes or just cross-chain transfers?
   - Are we amending supply / balances calculated at the address_balance stage?
   - If yes, should this just actually occur at the token transfer layer?

4. **Edge case concern**:
   - If USDC bridges from Ethereum to Arbitrum, does Ethereum show a burn and Arbitrum a mint?
   - If we don't have a bridge tagged or infra built out for it, could this lead to double-counting or under-counting across chains?

**Your Input**:
```
[Bridge address context]
```

---

### Q2.4: Data Provider Source Table Variations (12 Different Patterns!)

**Observation**: The `distinct_contract_addresses` macro has 12 different source table patterns:

| Provider | Table Pattern | Type Field Case | Example Chain |
|----------|--------------|-----------------|---------------|
| Dune | `zksync_dune.{chain}.traces` | lowercase 'create' | Monad, Kaia |
| Flipside | `{chain}_flipside.core.fact_traces` | UPPERCASE 'CREATE' | Ethereum, Polygon |
| Custom | `fact_{chain}_traces` | lowercase 'create' | Celo, Linea |
| Tron | `sonarx_tron.tron_share.transactions` | Special 'CreateSmartContract' | Tron |
| Aptos | `fact_events` | Filter by `tx_type` | Aptos |

**Questions**:
1. **Table Definition**
   - What is the purpose of the `distinct_contract_addresses` macro and corresponding outputs?
   - Where would you perform this work in a combined-chain world?
2. **Special cases**:
   - Stellar parsing contract addresses from transfer events (starts with 'C') - why is this necessary? No traces table?
   - TON filtering out wallet addresses from stablecoin transfers - is this the only way to identify contracts on TON?

**Your Input**:
```
[Macro context]
```

---

### Q2.5: What Are EOA Addresses and Why Do They Need Dimension Tables?

**Background Context**:
The `p2p_stablecoin_transfers` macro identifies "peer-to-peer" transfers (user wallet → user wallet) by filtering out transfers involving smart contracts.

**On blockchain:**
- **EOA (Externally Owned Account)**: A user wallet controlled by a private key (e.g., MetaMask wallet, Phantom wallet)
- **Contract Address**: A smart contract deployed on-chain (e.g., Uniswap pool, lending protocol, token contract)

**Observation**: For Solana, TON, and Near, there are dedicated `dim_{chain}_eoa_addresses` dimension tables that enumerate EOA addresses.

**Questions**:

1. **What exactly are `dim_{chain}_eoa_addresses` tables?**
   - What do they contain? Just a list of addresses that are EOAs?
   - How are these populated? Do you enumerate all user wallets that have ever made a transaction?
   - What's the source data? Transaction history? Some other on-chain data?
   - Roughly how large are these tables? Millions of addresses? Billions?

2. **Why do these tables exist for Solana/TON/Near but not EVM chains?**
   - Is this because these chains don't have a clear on-chain distinction between EOAs and contracts?
   - Or is it a data provider issue (Flipside doesn't surface contract creation events for these chains)?
   - Is there a fundamental blockchain architecture difference?
   - On Ethereum, you can identify contracts by checking if they have bytecode - do Solana/TON work differently?

3. **How are these tables maintained?**
   - Are they incrementally updated as new wallets transact?
   - Is there a discovery process to identify new EOAs?
   - Or was this a one-time historical build?
   - What happens when a new wallet makes its first transaction - how quickly does it get added?

4. **What's the completeness/accuracy?**
   - Do these tables capture ALL EOAs on the chain, or just ones that have transacted with stablecoins?
   - Are there known gaps or edge cases where EOAs are missing?
   - How confident can we be that an address NOT in this table is truly a contract?

5. **Performance and scale**:
   - How big are these tables in practice (row counts)?
   - Are they expensive to join against in queries?
   - Any known performance issues?

**Your Input**:
```
[What are EOA dimension tables, why do they exist, how are they built/maintained?]
```

---

### Q2.6: Why Opposite Patterns for EOA Detection (Exclusion vs Inclusion)?

**Observation**: The `p2p_stablecoin_transfers` macro uses completely opposite logic for different chain types:

**EVM Chains (Exclusion Pattern)** - Monad, Ethereum, Arbitrum, etc.:
```sql
-- Start with ALL transfers, then exclude any involving contracts
WHERE to_address NOT IN (SELECT contract_address FROM dim_contract_addresses)
  AND from_address NOT IN (SELECT contract_address FROM dim_contract_addresses)
-- Logic: "It's P2P if NEITHER side is a contract"
```

**Non-EVM Chains (Inclusion Pattern)** - Solana, TON, Near:
```sql
-- Start with nothing, only include transfers between known EOAs
INNER JOIN dim_{chain}_eoa_addresses ON from_address = address
INNER JOIN dim_{chain}_eoa_addresses ON to_address = address
-- Logic: "It's P2P if BOTH sides are confirmed EOAs"
```

**Questions**:

1. **Why the opposite approaches?**
   - **Exclusion (EVM)**: Assumes most addresses are EOAs, excludes the minority (contracts)
   - **Inclusion (Non-EVM)**: Assumes we can only confirm specific EOAs, includes the known subset
   - What drives this fundamental difference? Is it:
     - Chain architecture (how contracts work differently)?
     - Data availability (what contract data we can access)?
     - Address space density (how many contracts vs EOAs exist)?

2. **Accuracy trade-offs**:
   - **EVM exclusion risk**: If a new contract isn't in `dim_contract_addresses` yet, it gets counted as P2P (false positive - overstates P2P volume)
   - **Non-EVM inclusion risk**: If an EOA isn't in `dim_eoa_addresses` yet, it gets excluded from P2P (false negative - understates P2P volume)
   - Which approach is more accurate in practice?
   - Are these known issues that impact metrics?

3. **Performance implications**:
   - **EVM NOT IN subqueries**: Can be expensive with large contract dimension tables. Was this acceptable performance-wise?
   - **Non-EVM INNER JOINs**: Requires maintaining and joining to potentially massive EOA tables. Any performance bottlenecks?
   - Did you consider alternative approaches (e.g., EXISTS, LEFT JOIN with NULL check)?

4. **Could we standardize this?**
   - Is there a way to make all chains use the same pattern (either all exclusion or all inclusion)?
   - Or is the blockchain architecture difference fundamental enough that we need dual approaches?
   - For NextGen, should I preserve this dual pattern or try to unify?

5. **Edge cases**:
   - What about multi-sig wallets? Are they EOAs or contracts? (On Ethereum they're contracts, but on other chains?)
   - What about account abstraction / smart wallets?
   - Any other address types that blur the line between EOA and contract?

**Your Input**:
```
[Why opposite patterns? What drives exclusion vs inclusion logic? Accuracy and performance trade-offs?]
```

---

### Q2.7: Forward-Filling Balance Logic (Recursive CTE)

**Observation**: `stablecoin_balances` macro uses recursive CTE to forward-fill balances for every date:

```sql
date_range AS (
    SELECT min(date), address, contract FROM balances GROUP BY 2, 3
    UNION ALL
    SELECT dateadd(day, 1, date), address, contract FROM date_range
    WHERE date < current_date
)
```

**Questions**:
1. **Why forward-fill at all?**
   - Is this required for dashboards/reports that expect daily data points?
   - Could consumers handle sparse data (only dates with changes)?

2. **Why recursive CTE vs window function?**
   - Recursive CTEs are slower—was this the original implementation before window functions were mature?
   - Or is there a logic reason (e.g., need exact daily snapshots)?

3. **Performance impact**:
   - For addresses with 1+ years of history, this generates 365+ rows per address.
   - Was this acceptable performance-wise, or a known bottleneck?

4. **Backfill strategy**:
   - The comments mention "backfill 6 months at a time" to avoid > 4 hour runs.
   - Is this a common pattern? How often do backfills happen?

**Your Input**:
```
[Forward-fill context]
```

---

### Q2.8: What Does `stablecoin_balances` Add Beyond Filtering to Stablecoins?

**Background**: The `stablecoin_balances` macro reads from generic `fact_{chain}_address_balances` tables and JOINs to `fact_{chain}_stablecoin_contracts` to filter to only stablecoin balances.

**Core Observation**: Looking at the macro logic, it appears to:
1. Read from generic address balance tables (e.g., `fact_monad_address_balances`)
2. INNER JOIN to `fact_{chain}_stablecoin_contracts` (filters to stablecoins only)
3. Exclude burn addresses (e.g., Tron's `T9yD...`, TON's burn address)
4. Forward-fill balances to create daily snapshots
5. LEFT JOIN to pricing for USD values

**Question**: Is this effectively just filtering generic address balances to stablecoins, or is there stablecoin-specific logic that justifies a separate materialized table?

**Sub-questions**:

1. **Is there stablecoin-specific transformation logic?**
   - Beyond the INNER JOIN filter to stablecoin contracts, does this macro do anything unique to stablecoins?
   - Or is all the logic (forward-filling, pricing, burn address exclusion) generic enough to apply to any token?

2. **Why materialize this separately per chain?**
   - Why not just use the generic `fact_{chain}_address_balances` tables and filter to stablecoins at query time?
   - Was this a performance optimization (pre-filter to smaller dataset)?
   - Or were there reporting requirements that needed stablecoin-specific tables?

3. **Could we use dimension-based filtering instead?**
   - In NextGen, we have `gold_protocol_contracts` with `asset_class='stablecoin'`
   - Could we just do:
     ```sql
     SELECT ab.*
     FROM fact_{chain}_address_balances ab
     INNER JOIN gold_protocol_contracts pc
       ON ab.contract_address = pc.contract_address
     WHERE pc.asset_class = 'stablecoin'
     ```
   - Would this work, or is there something special about how stablecoin balances are calculated?

4. **Burn address exclusions**:
   - The macro excludes burn addresses for Tron and TON:
     ```sql
     {% if chain == 'tron' %}
         AND lower(address) != lower('t9yd14nj9j7xab4dbgeix9h8unkkhxuwwb')
     {% elif chain == 'ton' %}
         AND lower(address) != lower('EQAj-peZGPH-cC25EAv4Q-h8cBXszTmkch6ba6wXC8BM4xdo')
     ```
   - Should burn addresses be excluded from ALL token balances (not just stablecoins)?
   - Or is there a reason they're only excluded for stablecoin metrics?

5. **Materialization vs View trade-off**:
   - If we used a view that filters generic balances to stablecoins, would performance suffer?
   - Or was materialization necessary because downstream jobs (Job 9) need fast access?
   - What's the size difference between all token balances vs just stablecoin balances?

6. **Forward-filling necessity**:
   - Is forward-filling stablecoin-specific, or should ALL token balances be forward-filled?
   - Could forward-filling happen once in the generic balance table instead of per-asset-class?

**Your Input**:
```
[What incremental value does stablecoin_balances provide beyond filtering? Could we use generic balances + dimension join instead?]
```

---

## Section 3: Job 9 - The 348-Line Monster

### Q3.1: The Incremental Label Update Logic

**Observation**: Job 9 (`ez_*_stablecoin_metrics_by_address_with_labels`) has incredibly complex incremental logic (lines 222-290) that:
1. Finds addresses where labels changed
2. Reprocesses ALL HISTORICAL DATA for those addresses (up to 30 days for big chains)
3. UNIONs with new data

**Questions**:
1. **Why reprocess history when labels change?**
   - Do dashboards/reports require historically accurate labels?
   - Or is this to ensure consistent historical data?

2. **Performance trade-off**:
   - For a heavily-labeled address, this could reprocess thousands of rows.
   - Was this acceptable, or a known pain point?

3. **30-day limit for heavy chains**:
   - Why specifically 30 days for Ethereum, Solana, Tron, Polygon, BSC?
   - Is this a performance compromise (should be unlimited but can't be)?

4. **Alternative approaches considered?**:
   - Did you consider SCD Type 2 for labels (effective dates)?
   - Or is the full reprocessing approach simpler for downstream consumers?

**Your Input**:
```
[Label update logic context - why this complexity?]
```

---

### Q3.2: Full Outer Join on 4 Upstream Tables

**Observation**: Job 9 does FULL OUTER JOIN on:
- Job 5 (balances)
- Job 6 (all metrics)
- Job 7 (Artemis metrics)
- Job 8 (P2P metrics)

**Questions**:
1. **Why FULL OUTER JOIN?**
   - Are there addresses with balances but no activity (all metrics)?
   - Or addresses with activity but no balances?
   - What edge cases drove this decision?

2. **Performance implications**:
   - Four-way FULL OUTER JOIN is expensive. Was this a bottleneck?
   - Could this have been LEFT JOIN from balances (most complete set)?

3. **unique_id as join key**:
   - Why join on concatenated string (`date || address || contract`) vs composite key?
   - Is this for easier debugging, or was there a SQL reason?

**Your Input**:
```
[Job 9 join logic context]
```

---

### Q3.3: Chain-Specific Premint Supply Exclusions

**Observation**: Job 9 has complex logic to exclude premint addresses from supply calculations, with different patterns for different chains:

```sql
-- Ethereum & Tron: Exclude BOTH premint AND bridge
CASE WHEN address IN (premint UNION bridge) THEN 0 ELSE supply END

-- Solana, Celo, TON, etc: Exclude premint only
CASE WHEN address IN (premint) THEN 0 ELSE supply END

-- PLUS special case for Ethereum cUSD
AND NOT (address = '0x47ac0Fb4...' AND contract = '0xc5f0f7b6...')
```

**Questions**:
1. **Why exclude premint from supply?**
   - If tokens are minted to premint addresses, aren't they part of circulating supply?
   - Or is "circulating supply" different from "total supply" here?

2. **Ethereum cUSD special case**:
   - What is this address, and why does it need special treatment?
   - Is this a one-off fix for a specific bug/reporting issue?

3. **Should ALL premint be excluded?**
   - Or are there cases where premint addresses should count toward supply?
   - How do you determine the right treatment?

**Your Input**:
```
[Premint supply exclusion logic - this is critical for accurate metrics]
```

---

## Section 4: Artemis-Specific Filtering

### Q4.1: MEV Filtering

**Observation**: `stablecoin_metrics_artemis` excludes transfers where either side is labeled as MEV:

```sql
WHERE lower(from_category) != 'mev'
  AND lower(to_category) != 'mev'
```

**Questions**:
1. **Why exclude MEV?**
   - Are MEV bot transfers considered "noise" for business metrics?
   - Or do they inflate volume in misleading ways?

2. **What constitutes MEV?**
   - How are addresses labeled as MEV in `dim_all_addresses_labeled_gold`?
   - Is this manually curated, or algorithmically detected?

3. **Edge cases**:
   - What if MEV bot transfers are legitimate user activity (rare but possible)?
   - Any concerns about false positives?

**Your Input**:
```
[MEV filtering context]
```

---

### Q4.2: CEX Arbitrage Filtering

**Observation**: `stablecoin_metrics_artemis` excludes "intra-CEX" transfers (same exchange on both sides):

```sql
WHERE NOT (from_app = to_app
           AND from_sub_category IN ('cex', 'market_maker'))
```

**Questions**:
1. **Why exclude intra-CEX?**
   - Are these internal exchange movements that don't represent real economic activity?
   - Or arbitrage trades that inflate volume?

2. **Market maker inclusion**:
   - Why are market makers treated like CEXs?
   - Do they exhibit similar "internal movement" patterns?

3. **Labeling accuracy**:
   - How accurate is the `from_app` / `to_app` labeling?
   - Any known gaps or misclassifications?

4. **Previous Periods**:
   - This is an address label construct that may be updated over time. If a new address is labeled to an app that meets cex/market_maker, how do we ensure that historic metrics that use these dimension attributes in calculation logic are re-calculated?
   - Does this table experience a ton of churn?

**Your Input**:
```
[CEX filtering context]
```

---

### Q4.3: Max Transfer Per Transaction [PLACEHODLERS]

**Observation**: `stablecoin_metrics_artemis` uses `ROW_NUMBER() ... ORDER BY transfer_volume DESC` to keep only the largest transfer per transaction.

**Questions**:
1. **Why only the largest transfer?**
   - Are multi-transfer TXs typically MEV/arbitrage that should be counted once?
   - Or is this to avoid double-counting in some edge case?

2. **What about legitimate multi-transfer TXs?**
   - E.g., a user sending USDC to multiple recipients in one TX.
   - Does this approach under-count legitimate activity?

3. **Alternative approaches considered?**
   - Could you filter by TX type or other criteria instead?
   - Or is "largest only" a good heuristic?

**Your Input**:
```
[Max transfer per TX context]
```

---

## Section 5: Performance & Scale Questions

### Q5.1: Compute Resources

**Questions**:
1. **Warehouse sizing**: What Snowflake warehouses do these jobs run on? Any bottlenecks?
2. **Run frequency**: Are these daily? Hourly? On-demand?
3. **Failure rate**: Which jobs fail most often? Which chains are most problematic?
4. **Credit costs**: Roughly what % of total Snowflake spend is the stablecoin pipeline?
5. **Scale projections**: How does runtime scale as chains are added? Linear? Worse?

**Your Input**:
```
[Performance and scale context]
```

---

### Q5.2: Incremental Processing

**Observation**: All jobs use 3-day lookback for incremental processing.

**Questions**:
1. **Why 3 days?**
   - Is this to handle late-arriving data?
   - Or to allow for corrections/restatements?

2. **Data latency**:
   - What's typical data latency from providers (Flipside, Dune, etc.)?
   - Ever see data arrive > 3 days late?

3. **Incremental strategy**:
   - Most jobs use `incremental_strategy="merge"` with `unique_key`.
   - Any issues with this approach (e.g., slow merges)?

**Your Input**:
```
[Incremental processing context]
```

---


### Q6.2: Mint/Burn Detection in Chain Layers vs Macros

**Proposal**: Instead of 14 chain-specific branches in a macro, push mint/burn logic to Bronze layer per chain:

```sql
-- In bronze_monad_events.sql
is_mint = (event_name = 'Transfer' AND from_address = '0x00...00')
is_burn = (event_name = 'Transfer' AND to_address = '0x00...00')

-- In bronze_ethereum_events.sql
is_mint = (
    (event_name = 'Transfer' AND from_address = '0x00...00')
    OR event_name = 'Issue'
    OR from_address IN (SELECT premint_address FROM dim_ethereum_premint_addresses)
)
```

**Questions**:
1. **Is this missing any nuance?**
   - Your macro has 14 different patterns. Can they all be pushed to chain layers?
   - Or are there cross-chain patterns that need centralized logic?

2. **Premint/bridge addresses in dimension tables**:
   - Should these be in `gold_protocol_contracts` with `contract_subtype='premint'/'bridge'`?
   - Or separate dimension tables per chain?

3. **Solana's special case**:
   - Solana uses separate mint/burn action tables + transfer-based quasi-mints.
   - Can this logic live in Solana Bronze layer, or does it need to be upstream?

**Your Input**:
```
[Feedback on chain-layer mint/burn approach]
```

---

### Q6.3: Generic Token Processing vs Stablecoin-Specific

**Proposal**: Use generic `fact_evm_token_transfers` and `agg_evm_address_balances` (works for ALL tokens), then filter to stablecoins via JOIN:

```sql
SELECT *
FROM fact_evm_token_transfers
WHERE contract_address IN (
    SELECT contract_address
    FROM gold_protocol_contracts
    WHERE asset_class = 'stablecoin'
)
```

**Questions**:
1. **Does this lose any stablecoin-specific logic?**
   - Are there transformations that ONLY apply to stablecoins?
   - Or can everything be generalized to "tokens with mint/burn flags"?

2. **Premint supply calculations**:
   - Job 9 excludes premint addresses from supply.
   - Should this be a filter in the balance query, or a property of the premint contracts?

3. **Performance concerns**:
   - Generic token processing creates larger base tables.
   - Is filtering at query time acceptable, or should stablecoins remain separate for performance?

**Your Input**:
```
[Feedback on generic vs specific approach]
```

---

### Q6.4: What Am I Missing?

**Questions**:
1. **Edge cases not covered**:
   - Are there stablecoin-specific edge cases I haven't discovered yet?
   - Any "gotchas" that only show up with certain stablecoins or chains?

2. **Reporting requirements**:
   - Are there specific KPIs or metrics that need special handling?
   - Any regulatory/compliance requirements that affect calculation methods?

3. **Future chains**:
   - Any upcoming chains you know will be problematic?
   - Any advice for handling non-EVM chains (e.g., Cosmos, Polkadot)?

**Your Input**:
```
[What should I watch out for?]
```

---

## Section 7: Documentation & Knowledge Transfer

### Q7.1: Undocumented Decisions

**Questions**:
1. **What's not in the code?**
   - Are there design decisions or context that only exist in your head?
   - Any tribal knowledge that didn't make it into comments/docs?

2. **Failed experiments**:
   - Did you try other approaches that didn't work?
   - Any anti-patterns to avoid?

3. **Quick wins**:
   - If you could refactor one thing, what would it be?
   - Any technical debt you wish you'd addressed earlier?

**Your Input**:
```
[Undocumented context and lessons learned]
```

---

### Q7.2: Contacts & Resources

**Questions**:
1. **External contacts**:
   - Any contacts at Flipside, Dune, or Goldsky who helped with schema questions?
   - Any stablecoin issuer contacts (Circle, Tether) who provided context?

2. **Documentation sources**:
   - Any external documentation you relied on (blockchain specs, provider docs)?
   - Any internal wikis or Slack threads with historical context?

3. **Tools & scripts**:
   - Any one-off scripts or tools you used for analysis/validation?
   - Any SQL snippets for debugging/validating stablecoin metrics?

**Your Input**:
```
[Resources and contacts]
```

---

## Section 8: Priority Questions (If Time Is Limited)

If we only have time for a quick conversation, **these are my TOP 5 questions**:

### Priority 1: Premint Addresses
**What are premint addresses, how did you discover them, and why are they critical for supply calculations?**

This is my biggest knowledge gap. I need to understand this before designing any replacement.

### Priority 3: Bridge Addresses (Ethereum & Tron Only)
**What are bridge addresses, why only these two chains, and how should bridge mints/burns affect supply metrics?**

Need to understand if this is a cross-chain double-counting issue.

### Priority 4: Solana's Three-Way UNION
**Why does Solana need separate mint/burn tables plus transfer-based quasi-mints?**

This is the most complex chain-specific logic and I need to preserve it correctly.

### Priority 5: Job 9 Label Update Logic
**When labels change we need to reprocess historical data. What pain points are here and what would you do on a fresh start?**

This 348-line macro is the most complex piece and I want to understand if it's necessarily complex or could be simplified.

---