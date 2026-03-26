# Chain Evaluation Prompt

## Objective

Analyze the legacy implementation of **{CHAIN_NAME}** and create a comprehensive evaluation document that identifies chain-specific nuances, data provider patterns, and migration requirements.

**Deliverable**: `{CHAIN_NAME}_{PROVIDER}_MIGRATION_EVALUATION.md` in `nextgen_dbt/documentation/analyses/`

---

## Task 1: Analyze Legacy Implementation

### 1.1 Review Legacy Models

**Location**: `dbt/models/staging/{chain_name}/`

**Files to Review**:
- `fact_{chain}_events.sql`
- `fact_{chain}_transactions.sql`
- `fact_{chain}_token_transfers.sql`
- `fact_{chain}_decoded_events.sql`
- `fact_{chain}_native_token_transfers.sql` (if exists)
- `fact_{chain}_address_credits.sql` (if exists)
- `fact_{chain}_address_debits.sql` (if exists)
- `fact_{chain}_address_balances.sql` (if exists)

**What to Document**:
- Which macros each model calls
- Any hard-coded values (addresses, thresholds, etc.)
- Custom SQL logic not in macros
- Model dependencies and data flow
- Source table references

### 1.2 Review Provider-Specific Macros

**Location**: `dbt/macros/{provider}/`

**Macros by Provider**:
- **Flipside**: `clean_flipside_evm_events.sql`, `clean_flipside_evm_native_token_transfers.sql`
- **Dune**: `clean_dune_events.sql`, `clean_dune_evm_native_token_transfers.sql`
- **Goldsky**: `clean_goldsky_events_v2.sql`, `clean_goldsky_transactions.sql`, `clean_goldsky_traces.sql`

**What to Document**:
- Data extraction patterns (column mappings, type conversions)
- Provider-specific transformations
- Any chain-specific parameters passed to macros

### 1.3 Search for Chain-Specific Conditionals

**Search Command**:
```bash
grep -ri "{chain_name}" dbt/macros/ | tee chain_conditionals.txt
```

**Common Patterns to Identify**:
- `{% if chain == '{chain_name}' %}`
- `when '{chain_name}' then ...`
- `chain in ('chain1', 'chain2', '{chain_name}')`
- `chain not in ('exclude1', 'exclude2')` (check if chain is excluded)

**Files with Chain Conditionals** (check these specifically):
- `dbt/macros/address_balances/evm_address_balances.sql`
- `dbt/macros/address_balances/evm_address_credits.sql`
- `dbt/macros/address_balances/evm_address_debits.sql`
- `dbt/macros/standardization/decode_artemis_events.sql`
- `dbt/macros/stablecoins/agg_chain_stablecoin_transfers.sql`

**For Each Conditional, Document**:
- File path and line number
- What the conditional does
- Why it exists (business logic, data quality workaround, special handling)
- Whether it's still needed in nextgen architecture

### 1.4 Identify Chain-Specific Nuances

**Look for these patterns**:

1. **Genesis Transactions**:
   - Does the chain have genesis transactions with special handling?
   - Example: Ethereum has genesis transactions with `$0.31` fallback pricing

2. **Custom Fee Handling**:
   - Does the chain have special fee fields?
   - Example: Celo has `fee_currency` field for multi-token gas payments

3. **Special Transaction Types**:
   - Are there chain-specific transaction types beyond 0, 1, 2?
   - Are there unique opcodes or call types?

4. **Stablecoin-Specific Logic**:
   - Are there premint addresses that should be excluded from transfers?
   - Check `macros/stablecoins/agg_chain_stablecoin_transfers.sql` for chain name

5. **Address Balance Exclusions**:
   - Are there addresses excluded from balance calculations?
   - Check `macros/address_balances/evm_address_credits.sql` and `evm_address_debits.sql`

6. **Data Quality Workarounds**:
   - Are there filters for null/invalid data?
   - Are there special deduplication rules?

7. **Business Logic Requirements**:
   - Are there chain-specific metric calculations?
   - Are there special event decoding rules?

---

## Task 2: Compare with NextGen Reference Implementation

### 2.1 Identify Reference Implementation

**Based on Data Provider**:
- **Flipside** → Reference: `nextgen_dbt/models/chains/evm/ethereum/flipside/`
- **Dune** → Reference: `nextgen_dbt/models/chains/evm/kaia/dune/`
- **Goldsky (L1)** → Reference: `nextgen_dbt/models/chains/evm/celo/goldsky/`
- **Goldsky (L2)** → Reference: `nextgen_dbt/models/chains/evm/abstract/goldsky/`

**If Chain is L2** (regardless of provider):
- **Also Reference**: `nextgen_dbt/models/chains/evm/abstract/goldsky/` or `nextgen_dbt/models/chains/evm/base/flipside/` for L2-specific field handling

### 2.2 Review Reference Implementation Structure

**Directories to Review**:
```
nextgen_dbt/models/chains/evm/{reference_chain}/{provider}/
├── raw/              (RAW layer: source extraction)
├── bronze/           (BRONZE layer: transformations)
├── silver/           (SILVER layer: standardization)
├── gold/             (GOLD layer: production views)
└── development_assets/
```

**What to Compare**:
1. **RAW Layer**:
   - Source table access patterns
   - Column extraction approach
   - Type casting patterns
   - Deduplication logic

2. **BRONZE Layer**:
   - Address normalization approach
   - Hex-to-numeric conversions
   - Fee calculations
   - Chain metadata injection
   - Row hashing strategy

3. **SILVER Layer**:
   - Enrichment patterns (events → transactions joins)
   - Schema standardization approach
   - UNION operations (e.g., genesis transactions)

4. **GOLD Layer**:
   - Business logic flags
   - Test mode implementation

### 2.3 Review Provider-Specific Migration Guide

**Read the consolidated migration guide** (do NOT copy entire guide into evaluation):
- **All providers**: `nextgen_dbt/documentation/agents/CHAIN_MIGRATION_GUIDE.md` (covers Dune, Flipside, Goldsky, and SonarX patterns)

**Extract Key Patterns**:
- Data format differences (hex formats, gas price units, timestamp timezones)
- Provider simplifications (pre-computed fields, direct addresses in logs)
- Provider limitations (missing fields to NULL pad)
- Critical type conversions needed

### 2.4 Identify Gaps and Differences

**Compare legacy patterns to nextgen patterns**:
1. What legacy logic exists that's NOT in the reference implementation?
2. What reference implementation features are NOT in legacy?
3. Are there data format differences that need special handling?
4. Are there fields in legacy that don't exist in the provider's raw data?

---

## Task 3: Create Evaluation Document

**Document Structure**: `{CHAIN_NAME}_{PROVIDER}_MIGRATION_EVALUATION.md`

### Required Sections

#### 1. Overview
- Chain name, type (L1/L2), VM type (EVM)
- Data provider (Flipside/Dune/Goldsky)
- Legacy location: `dbt/models/staging/{chain_name}/`
- Target location: `nextgen_dbt/models/chains/evm/{chain_name}/{provider}/`
- Reference implementation(s) used

#### 2. Legacy Implementation Summary
- List of legacy models and their purposes
- Provider-specific macros used
- Data flow and dependencies
- Estimated volume (number of models, lines of code)

#### 3. Chain-Specific Nuances
For each nuance identified:
- **What**: Description of the special handling
- **Where**: File path and line numbers
- **Why**: Business logic reason or data quality workaround
- **Migration Strategy**: How to handle in nextgen layers

**Example**:
```markdown
### Genesis Transactions (Ethereum Pattern)
- **What**: Separate genesis transactions table with $0.31 fallback pricing
- **Where**: `dbt/models/staging/ethereum/fact_ethereum_genesis_transactions.sql`
- **Why**: Genesis block has special pricing rules
- **Migration Strategy**: Create `bronze_ethereum_genesis_transactions.sql`, UNION in Silver layer
```

#### 4. Chain-Specific Conditionals Summary
Table format:

| File | Line | Condition | Purpose | Keep in NextGen? |
|------|------|-----------|---------|------------------|
| `evm_address_credits.sql` | 45 | `chain != 'ethereum'` | Exclude genesis credits | No - handle in chain layer |

#### 5. Data Provider Format Analysis
Based on provider-specific guide and reference implementation:

**Source Tables**:
- Database.Schema.Table format
- Access pattern (direct SQL / parquet extraction)

**Critical Format Characteristics**:
- Gas price units (Wei/Gwei)
- Timestamp timezone (UTC / America/Los_Angeles)
- Nonce format (numeric / hex with 0x / hex without 0x)
- Address case (mixed / uppercase / lowercase)
- Value format (float / hex string / decimal string)
- Topics format (individual columns / comma-separated string)

**Provider Simplifications**:
- Pre-computed fields (e.g., Dune's BLOCK_DATE)
- Transaction addresses in logs? (Dune: yes, Flipside: yes, Goldsky: no)
- Fields provided that other providers don't have

**Provider Limitations**:
- Fields NOT provided (e.g., origin_function_signature for Dune/Goldsky)
- Fields to NULL pad for schema alignment

#### 6. Reference Implementation Comparison

**Reference Chain(s)**:
- Primary: {Ethereum/Kaia/Abstract} ({Provider})
- Secondary (if L2): Abstract (Goldsky) for L2 patterns

**Key Patterns to Adopt**:
- List 3-5 key implementation patterns from reference
- Example: "Use `split_part()` for topics array construction (Goldsky pattern)"

**Differences from Reference**:
- List differences between this chain and reference
- Example: "Chain has genesis transactions (like Ethereum), but Kaia does not"

#### 7. Migration Plan Summary

**Phase 1: Prerequisites**
- [ ] Add chain to `gold_chains_metadata` seed (see DIM_CHAINS_SETUP.md)
- [ ] Extract sample data to `development_assets/sample_data/`
- [ ] Verify source table access and permissions

**Phase 2: Implementation**
- [ ] RAW layer (4 models: blocks, transactions, events, traces)
- [ ] BRONZE layer (4 models + chain-specific transformations)
- [ ] SILVER layer (4 models + enrichment if needed)
- [ ] GOLD layer (4 views + business logic flags)

**Phase 3: Integration**
- [ ] Add to unified layer (fact_evm_* tables)
- [ ] Verify schema alignment with reference chain
- [ ] Test CORE layer auto-processing

**Phase 4: Validation**
- [ ] Row count comparison (legacy vs nextgen)
- [ ] Schema validation (UNION ALL test)
- [ ] Business logic verification (spot-check metrics)

#### 8. Effort Estimate

**Complexity Assessment**: Low / Medium / High

**Factors**:
- Data format complexity (hex conversions, timezone, etc.)
- Chain-specific nuances (genesis txs, custom logic)
- Provider simplifications vs complications
- Amount of legacy conditional logic to migrate

**Time Estimates** (in hours):

| Layer | Complexity | Time Estimate |
|-------|------------|---------------|
| Prerequisites | Low/Med/High | X-Y hours |
| RAW (4 models) | Low/Med/High | X-Y hours |
| BRONZE (4 models) | Low/Med/High | X-Y hours |
| SILVER (4 models) | Low/Med/High | X-Y hours |
| GOLD (4 views) | Low/Med/High | X-Y hours |
| Unified Integration | Low/Med/High | X-Y hours |
| Testing & Validation | Low/Med/High | X-Y hours |
| **Total** | | **X-Y hours** |

#### 9. Risks and Mitigations

**Identified Risks**:
1. **Risk**: Description
   - **Impact**: High/Medium/Low
   - **Mitigation**: Specific action to take
   - **Example**: "Risk: Gas price may be in wrong units. Impact: High. Mitigation: Verify with sample data, add unit tests"

**Common Risk Areas**:
- Data format assumptions (verify with sample data!)
- Schema alignment (run validation query early)
- Missing fields (NULL pad with correct types)
- Performance (monitor build times, optimize clustering)
- Legacy business logic (ensure all conditionals migrated)

#### 10. Success Criteria

**Required Validations**:
- [ ] All layers build successfully with test mode
- [ ] Row counts within 1% of legacy implementation
- [ ] Schema validation passes (UNION ALL with Ethereum succeeds)
- [ ] CORE layer automatically processes chain (native transfers, balances appear)
- [ ] Sample metric spot-checks match legacy values
- [ ] Incremental builds complete in < 15 minutes

#### 11. Next Steps

**Recommended Approach**:
1. Review this evaluation with team
2. Complete prerequisites (gold_chains_metadata, sample data)
3. Start with RAW layer implementation
4. Proceed layer-by-layer with testing at each stage
5. Integration and validation last

**Questions to Resolve** (if any):
- List any open questions or uncertainties
- Example: "Need to confirm: Does chain have genesis transactions?"

---

## Output Guidelines

**Be Specific**:
- Include file paths, line numbers, SQL snippets
- Provide concrete examples, not generalizations
- Quantify where possible (number of files, conditionals, etc.)

**Be Actionable**:
- Each finding should inform migration decisions
- Each risk should have a clear mitigation
- Migration plan should be executable

**Be Concise**:
- Focus on differences and nuances, not repeating standard patterns
- Reference guides rather than copying their content
- Use tables and lists for clarity

**Reference, Don't Repeat**:
- Don't copy entire migration guide sections
- Reference: "See DUNE_CHAIN_MIGRATION_GUIDE.md section X for hex conversion patterns"
- Focus on chain-specific findings, not universal patterns

---

## Template Variables

- `{CHAIN_NAME}`: Chain name (lowercase, e.g., "optimism", "base")
- `{PROVIDER}`: Data provider (Flipside/Dune/Goldsky)
- `{chain_name}`: Same as CHAIN_NAME, for use in paths

