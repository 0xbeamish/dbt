# Phase 5: Add Core EVM Schema Documentation and Tests

**PR Title:** `test: add schema documentation and tests for core EVM fact tables`
**Risk Level:** Low
**Estimated Effort:** 3-4 hours
**Files Modified:** 2 (1 new schema.yml, 1 updated schema.yml)

## Items Addressed
- TD-09: 10+ core EVM models have no schema/tests
- TD-10: Models with unique_key but no unique test

## Dependencies
- **Depends on:** Nothing (parallel-safe with Phases 1-4)
- **Blocks:** Nothing

## Background

The core EVM fact tables are the most important production tables in the nextgen pipeline. They are the cross-chain unified layer (`models/chains/evm/all/`) and the core enrichment pipeline (`models/core/evm/`). Despite their importance, they have no column-level documentation and minimal or no test coverage.

The Ethereum gold layer (`models/chains/evm/ethereum/flipside/gold/schema.yml`) serves as the reference for documentation style, with full column descriptions and data types. We follow this convention for the unified and core EVM layers.

The existing `models/core/evm/schema.yml` has partial coverage: only `fact_evm_enriched_token_transfers` (with a single column test on `price_usd`) and `fact_evm_native_transfers` (description only). All other models in that directory have zero schema coverage.

## Changes

### New File: `models/chains/evm/all/schema.yml`

```yaml
version: 2

models:
  # ===========================================================================
  # fact_evm_blocks
  # ===========================================================================
  - name: fact_evm_blocks
    description: >
      Cross-chain unified EVM blocks. Config-driven UNION ALL of all EVM chain
      gold block tables. Chains are defined in dbt_project.yml vars.evm_chains.
      Materialized as an incremental merge with hash-based change detection.
    config:
      materialized: incremental
      unique_key: [block_number, artemis_chain_id]
      incremental_strategy: merge
      database: GOLD
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - block_number
            - artemis_chain_id
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
    columns:
      - name: block_number
        description: "Sequential counter representing the position of a block in the blockchain since genesis (block 0)"
        tests:
          - not_null
      - name: block_hash
        description: "The unique 32-byte Keccak-256 hash of the block header, prefixed with '0x'"
      - name: block_timestamp
        description: "UTC timestamp when the block was produced by validators/miners"
        tests:
          - not_null
      - name: block_date
        description: "Date extracted from block_timestamp for clustering and optimized joins"
        tests:
          - not_null
      - name: network
        description: "Network identifier within the blockchain (e.g., 'mainnet', 'testnet')"
      - name: tx_count
        description: "Number of transactions included in the block"
      - name: size
        description: "Block size in bytes"
      - name: miner
        description: "Address that received block rewards (normalized to lowercase)"
      - name: mix_hash
        description: "256-bit hash used in PoW mining process. Post-merge, contains prevRandao for randomness"
      - name: extra_data
        description: "Arbitrary data included by block producer (max 32 bytes)"
      - name: parent_hash
        description: "Hash of the previous block (block_number - 1)"
      - name: gas_used
        description: "Total gas consumed by all transactions in the block"
      - name: gas_limit
        description: "Maximum gas allowed for all transactions in this block"
      - name: base_fee_per_gas
        description: "Base fee per gas unit in wei (EIP-1559 chains only)"
      - name: blob_gas_used
        description: "Gas consumed by blob transactions (EIP-4844, post-Dencun). NULL for pre-Dencun blocks and chains without blob support"
      - name: excess_blob_gas
        description: "Excess blob gas above target, affects next block's blob base fee. NULL for pre-Dencun blocks"
      - name: difficulty
        description: "Mining difficulty at block production time. 0 for PoS chains post-merge"
      - name: sha3_uncles
        description: "Keccak-256 hash of uncle blocks list"
      - name: uncle_blocks
        description: "Array of uncle block headers (PoW only, empty for PoS)"
      - name: nonce
        description: "Proof-of-Work nonce value. Post-merge and PoS chains typically show 0x0000000000000000"
      - name: receipts_root
        description: "Merkle root of all transaction receipts in the block"
      - name: state_root
        description: "Merkle root of the entire blockchain state after executing this block"
      - name: transactions_root
        description: "Merkle root of all transactions in the block"
      - name: logs_bloom
        description: "2048-bit bloom filter containing all log addresses and topics from the block's transactions"
      - name: parent_beacon_block_root
        description: "Root hash of the parent beacon chain block (post-merge Ethereum, NULL for other chains)"
      - name: withdrawals
        description: "Array of validator withdrawals from beacon chain (NULL for non-PoS chains)"
      - name: withdrawals_root
        description: "Merkle root of all withdrawals in the block (NULL for non-PoS chains)"
      - name: requests_hash
        description: "Hash of requests in the block"
      - name: builder_name
        description: "MEV builder name (Ethereum-specific enrichment from builder_tags seed, NULL for other chains)"
      - name: builder_censors
        description: "MEV builder censorship status (Ethereum-specific enrichment, NULL for other chains)"
      - name: builder_entity
        description: "MEV builder entity type (Ethereum-specific enrichment, NULL for other chains)"
      - name: builder_category
        description: "MEV builder category (Ethereum-specific enrichment, NULL for other chains)"
      - name: block_burn
        description: "Computed metric: gas_used * base_fee_per_gas (native token burned in block). NULL when base_fee_per_gas is NULL"
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: chain
        description: "Human-readable chain name for filtering (e.g., 'ethereum', 'kaia', 'abstract')"
        tests:
          - not_null
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
        tests:
          - not_null
      - name: source_system
        description: "Source data provider identifier (e.g., 'flipside', 'dune', 'goldsky')"
        tests:
          - not_null
      - name: ingested_at
        description: "Timestamp when the record was first ingested into Bronze layer (never changes after initial load)"
      - name: updated_at
        description: "Timestamp when the record was last updated in the pipeline (updates on every write)"
      - name: source_row_hash
        description: "MD5 hash of mutable content fields for incremental change detection (excludes immutable unique key fields)"
        tests:
          - not_null
      - name: _dbt_load_type
        description: "Observability column tracking how each row was loaded: NEW_CHAIN, INCREMENTAL, FORCED_FULL, or FULL_REFRESH"

  # ===========================================================================
  # fact_evm_events
  # ===========================================================================
  - name: fact_evm_events
    description: >
      Cross-chain unified EVM event logs. Config-driven UNION ALL of all EVM
      chain gold event tables. Includes override columns for pre-computed decoded
      logs (genesis transfers, special events). Chains defined in dbt_project.yml.
    config:
      materialized: incremental
      unique_key: [transaction_hash, event_index, artemis_chain_id]
      incremental_strategy: merge
      database: GOLD
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - event_index
            - artemis_chain_id
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
    columns:
      - name: block_number
        description: "Sequential counter representing the position of a block in the blockchain since genesis (block 0)"
        tests:
          - not_null
      - name: block_timestamp
        description: "UTC timestamp when the block was produced by validators/miners"
        tests:
          - not_null
      - name: block_date
        description: "Date extracted from block_timestamp for clustering and optimized joins"
        tests:
          - not_null
      - name: transaction_hash
        description: "Unique 66-character identifier for the transaction containing this event (0x + 64 hex chars)"
        tests:
          - not_null
      - name: transaction_index
        description: "Zero-indexed position of the transaction within its block"
      - name: event_index
        description: "Zero-based sequential position of the event within the transaction's execution"
        tests:
          - not_null
      - name: contract_address
        description: "Smart contract address that emitted this event (normalized to lowercase)"
      - name: topics
        description: "Array containing all indexed parameters of the event"
      - name: topic_0
        description: "Event signature hash - keccak256 of the event declaration (e.g., Transfer, Approval)"
      - name: topic_1
        description: "First indexed parameter of the event (if exists)"
      - name: topic_2
        description: "Second indexed parameter of the event (if exists)"
      - name: topic_3
        description: "Third indexed parameter of the event (if exists)"
      - name: data
        description: "Hex-encoded non-indexed event parameters"
      - name: event_removed
        description: "Boolean flag indicating if the event was removed due to chain reorganization"
      - name: origin_function_signature
        description: "Function signature (first 4 bytes) of the called method (0x + 8 hex characters)"
      - name: tx_succeeded
        description: "Boolean indicator of transaction success"
      - name: topic_data
        description: "Computed column - concatenation of topic_1, topic_2, topic_3 (standard EVM pattern)"
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: chain
        description: "Human-readable chain name for filtering (e.g., 'ethereum', 'kaia', 'abstract')"
        tests:
          - not_null
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
        tests:
          - not_null
      - name: has_override
        description: "Boolean flag: true when override_decoded_log is populated (e.g., genesis transfers)"
      - name: override_event_type
        description: "Type of override when has_override is true (e.g., 'genesis_transfer', 'tip20_transfer')"
      - name: override_decoded_log
        description: "Pre-computed decoded log variant. Bypasses UDF decoding when has_override is true"
      - name: tx_to_address
        description: "Transaction recipient address (normalized to lowercase). Used for downstream investigations"
      - name: tx_from_address
        description: "Transaction sender address (normalized to lowercase). Used for USDT Issue/Redeem standardization"
      - name: source_system
        description: "Source data provider identifier (e.g., 'flipside', 'dune', 'goldsky')"
        tests:
          - not_null
      - name: ingested_at
        description: "Timestamp when the record was first ingested into Bronze layer (never changes after initial load)"
      - name: updated_at
        description: "Timestamp when the record was last updated in the pipeline (updates on every write)"
      - name: source_row_hash
        description: "MD5 hash of mutable content fields for incremental change detection (excludes immutable unique key fields)"
        tests:
          - not_null
      - name: _dbt_load_type
        description: "Observability column tracking how each row was loaded: NEW_CHAIN, INCREMENTAL, FORCED_FULL, or FULL_REFRESH"

  # ===========================================================================
  # fact_evm_traces
  # ===========================================================================
  - name: fact_evm_traces
    description: >
      Cross-chain unified EVM traces (internal transactions). Config-driven UNION ALL
      of all EVM chain gold trace tables. Includes computed is_native_transfer_from_trace
      flag for downstream native transfer extraction. Chains defined in dbt_project.yml.
    config:
      materialized: incremental
      unique_key: [transaction_hash, trace_index, artemis_chain_id]
      incremental_strategy: merge
      database: GOLD
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - trace_index
            - artemis_chain_id
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
    columns:
      - name: block_number
        description: "Sequential counter representing the position of a block in the blockchain since genesis (block 0)"
        tests:
          - not_null
      - name: block_timestamp
        description: "UTC timestamp when the block was produced by validators/miners"
        tests:
          - not_null
      - name: block_date
        description: "Date extracted from block_timestamp for clustering and optimized joins"
        tests:
          - not_null
      - name: transaction_hash
        description: "Unique 66-character identifier for the transaction containing this trace (0x + 64 hex chars)"
        tests:
          - not_null
      - name: transaction_index
        description: "Zero-indexed position of the transaction within its block"
      - name: trace_index
        description: "Sequential index of the trace within the transaction's execution"
        tests:
          - not_null
      - name: from_address
        description: "Address that initiated this specific internal call (normalized to lowercase)"
      - name: to_address
        description: "Destination address for this internal call (normalized to lowercase)"
      - name: input
        description: "Hex-encoded input data for this trace (function call data)"
      - name: output
        description: "Hex-encoded output data from trace execution"
      - name: type
        description: "The type of EVM operation performed (e.g., 'CALL', 'DELEGATECALL', 'STATICCALL', 'CREATE')"
      - name: identifier
        description: "Trace position descriptor in the execution tree (mapped from trace_address)"
      - name: sub_traces
        description: "Count of immediate child traces spawned by this trace"
      - name: value
        description: "Amount of native token transferred in token units (not Wei). Already converted from Wei"
      - name: value_precise_raw
        description: "Numeric representation of value preserving exact precision (converted from VARCHAR to NUMERIC in Bronze)"
      - name: value_precise
        description: "String representation of numeric values adjusted for human readability while maintaining precision"
      - name: value_hex
        description: "Hexadecimal representation of transaction values as provided by the blockchain RPC"
      - name: gas
        description: "Gas allocated to this specific trace execution"
      - name: gas_used
        description: "Actual gas consumed by this trace execution"
      - name: tx_from_address
        description: "Transaction sender address (normalized to lowercase)"
      - name: tx_to_address
        description: "Transaction recipient address (normalized to lowercase)"
      - name: origin_function_signature
        description: "Function signature (first 4 bytes) of the called method (0x + 8 hex characters)"
      - name: trace_succeeded
        description: "Boolean indicating if the trace executed successfully"
      - name: error_reason
        description: "Technical reason for trace failure (NULL on success)"
      - name: revert_reason
        description: "Human-readable revert message from contract require/revert statements (NULL on success)"
      - name: tx_succeeded
        description: "Boolean indicator of the parent transaction's success"
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: chain
        description: "Human-readable chain name for filtering (e.g., 'ethereum', 'kaia')"
        tests:
          - not_null
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
        tests:
          - not_null
      - name: source_system
        description: "Source data provider identifier (e.g., 'flipside', 'dune', 'goldsky')"
        tests:
          - not_null
      - name: ingested_at
        description: "Timestamp when the record was first ingested into Bronze layer (never changes after initial load)"
      - name: updated_at
        description: "Timestamp when the record was last updated in the pipeline (updates on every write)"
      - name: source_row_hash
        description: "MD5 hash of mutable content fields for incremental change detection (excludes immutable unique key fields)"
        tests:
          - not_null
      - name: is_native_transfer_from_trace
        description: "Computed boolean flag: true when trace represents a native token transfer (tx_succeeded, trace_succeeded, not DELEGATECALL/STATICCALL, value > 0)"
      - name: _dbt_load_type
        description: "Observability column tracking how each row was loaded: NEW_CHAIN, INCREMENTAL, FORCED_FULL, or FULL_REFRESH"

  # ===========================================================================
  # fact_evm_transactions
  # ===========================================================================
  - name: fact_evm_transactions
    description: >
      Cross-chain unified EVM transactions. Config-driven UNION ALL of all EVM
      chain gold transaction tables. Includes computed is_native_transfer_from_tx
      and is_gas_fee flags for downstream native transfer and gas fee extraction.
      Chains defined in dbt_project.yml.
    config:
      materialized: incremental
      unique_key: [transaction_hash, artemis_chain_id]
      incremental_strategy: merge
      database: GOLD
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - artemis_chain_id
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
    columns:
      - name: block_number
        description: "Sequential counter representing the position of a block in the blockchain since genesis (block 0)"
        tests:
          - not_null
      - name: block_timestamp
        description: "UTC timestamp when the block was produced by validators/miners"
        tests:
          - not_null
      - name: block_date
        description: "Date extracted from block_timestamp for clustering and optimized joins"
        tests:
          - not_null
      - name: transaction_hash
        description: "Unique 66-character identifier for the transaction (0x + 64 hex chars)"
        tests:
          - not_null
      - name: from_address
        description: "The externally-owned account (EOA) or contract address that initiated the transaction (normalized to lowercase)"
      - name: to_address
        description: "The destination address for the transaction - either an EOA or contract address (normalized to lowercase). NULL for contract creation transactions"
      - name: origin_function_signature
        description: "Function signature (first 4 bytes) of the called method (0x + 8 hex characters)"
      - name: value
        description: "Amount of native token transferred in token units (not Wei). Already converted from Wei"
      - name: value_precise_raw
        description: "String representation of numeric values preserving exact precision without any adjustments"
      - name: value_precise
        description: "String representation of numeric values adjusted for human readability while maintaining precision"
      - name: tx_fee
        description: "Total fee paid for transaction execution in native token units"
      - name: tx_fee_precise
        description: "Exact transaction fee as string to prevent floating-point precision loss"
      - name: tx_succeeded
        description: "Boolean indicator of transaction success"
      - name: tx_type
        description: "Transaction envelope type (EIP-2718): 0=Legacy, 1=AccessList, 2=EIP-1559, 3=Blob"
      - name: nonce
        description: "Sequential counter of transactions sent by the from_address"
      - name: transaction_index
        description: "Zero-indexed position of transaction within its block"
      - name: input_data
        description: "Encoded data sent with the transaction, containing function calls and parameters"
      - name: gas_price
        description: "Price per gas unit in Wei (standardized from provider-native units in Bronze layer)"
      - name: effective_gas_price
        description: "Actual price paid per gas unit for EIP-1559 transactions, in Wei"
      - name: gas_used
        description: "Actual gas units consumed by transaction execution"
      - name: gas_limit
        description: "Maximum gas units the sender is willing to consume for this transaction"
      - name: cumulative_gas_used
        description: "Running total of gas consumed by all transactions up to and including this transaction within the block"
      - name: max_fee_per_gas
        description: "Maximum total fee per gas unit sender is willing to pay (EIP-1559), in Wei"
      - name: max_priority_fee_per_gas
        description: "Maximum tip per gas unit for validator (EIP-1559), in Wei"
      - name: blob_versioned_hashes
        description: "Array of blob commitment hashes for EIP-4844 transactions (NULL for non-blob transactions)"
      - name: max_fee_per_blob_gas
        description: "Maximum price sender will pay per blob gas unit, in Wei (NULL for non-blob transactions)"
      - name: blob_gas_used
        description: "Gas consumed by blob transactions (EIP-4844, post-Dencun). NULL for non-blob transactions"
      - name: blob_gas_price
        description: "Actual price paid per blob gas unit, in Wei (NULL for non-blob transactions)"
      - name: y_parity
        description: "Y coordinate parity for signature recovery (EIP-2098)"
      - name: access_list
        description: "Array of addresses and storage keys for optimized gas costs (EIP-2930)"
      - name: authorization_list
        description: "EIP-7702 authorization entries for EOA delegation (NULL for non-7702 transactions)"
      - name: r
        description: "R component of ECDSA signature (32 bytes)"
      - name: s
        description: "S component of ECDSA signature (32 bytes)"
      - name: v
        description: "Recovery identifier for ECDSA signature"
      - name: fallback_price
        description: "Fallback price for genesis transactions (e.g., $0.31 for Ethereum genesis). NULL for regular transactions"
      - name: l1_fee
        description: "L1 settlement fee for L2 chains (NULL for L1 chains). Used in revenue: fees = (gas_price * gas_used) + l1_fee"
      - name: l1_transaction_metadata
        description: "L1 transaction metadata JSON for L2 chains (NULL for L1 chains)"
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: chain
        description: "Human-readable chain name for filtering (e.g., 'ethereum', 'kaia', 'abstract')"
        tests:
          - not_null
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
        tests:
          - not_null
      - name: source_system
        description: "Source data provider identifier (e.g., 'flipside', 'dune', 'goldsky')"
        tests:
          - not_null
      - name: ingested_at
        description: "Timestamp when the record was first ingested into Bronze layer (never changes after initial load)"
      - name: updated_at
        description: "Timestamp when the record was last updated in the pipeline (updates on every write)"
      - name: source_row_hash
        description: "MD5 hash of mutable content fields for incremental change detection (excludes immutable unique key fields)"
        tests:
          - not_null
      - name: is_native_transfer_from_tx
        description: "Computed boolean flag: true when transaction represents a native token transfer (value > 0, valid to_address, not zero address, from != to)"
      - name: is_gas_fee
        description: "Computed boolean flag: true when transaction has gas fees to extract (gas_used > 0 and gas_price is not null)"
      - name: _dbt_load_type
        description: "Observability column tracking how each row was loaded: NEW_CHAIN, INCREMENTAL, FORCED_FULL, or FULL_REFRESH"
```

### Updated File: `models/core/evm/schema.yml`

This replaces the existing partial schema.yml with comprehensive documentation and tests for all 9 models in the directory.

```yaml
version: 2

models:
  # ===========================================================================
  # fact_evm_decoded_events
  # ===========================================================================
  - name: fact_evm_decoded_events
    description: >
      Decoded EVM event logs. Joins fact_evm_events with dim_events_silver to decode
      event parameters using a UDF. Supports override bypass for pre-computed decoded
      logs (genesis transfers, special events). Includes chain+event registry for
      incremental new-event detection.
    config:
      materialized: incremental
      unique_key: [transaction_hash, event_index, artemis_chain_id]
      incremental_strategy: merge
      database: CORE
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - event_index
            - artemis_chain_id
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
    columns:
      - name: block_number
        description: "Sequential counter representing the position of a block in the blockchain since genesis (block 0)"
        tests:
          - not_null
      - name: block_timestamp
        description: "UTC timestamp when the block was produced by validators/miners"
        tests:
          - not_null
      - name: block_date
        description: "Date extracted from block_timestamp for clustering and optimized joins"
        tests:
          - not_null
      - name: transaction_hash
        description: "Unique 66-character identifier for the transaction containing this event (0x + 64 hex chars)"
        tests:
          - not_null
      - name: transaction_index
        description: "Zero-indexed position of the transaction within its block"
      - name: event_index
        description: "Zero-based sequential position of the event within the transaction's execution"
        tests:
          - not_null
      - name: contract_address
        description: "Smart contract address that emitted this event (normalized to lowercase)"
      - name: topic_0
        description: "Event signature hash - keccak256 of the event declaration"
      - name: topics
        description: "Array containing all indexed parameters of the event"
      - name: topic_data
        description: "Computed column - concatenation of topic_1, topic_2, topic_3 (standard EVM pattern)"
      - name: data
        description: "Hex-encoded non-indexed event parameters"
      - name: tx_to_address
        description: "Transaction recipient address (normalized to lowercase)"
      - name: tx_from_address
        description: "Transaction sender address (normalized to lowercase). Used for USDT Issue/Redeem standardization"
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: chain
        description: "Human-readable chain name for filtering (e.g., 'ethereum', 'kaia', 'abstract')"
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
      - name: source_system
        description: "Source data provider identifier (e.g., 'flipside', 'dune', 'goldsky')"
      - name: ingested_at
        description: "Timestamp when the record was first ingested into Bronze layer (never changes after initial load)"
      - name: upstream_source_row_hash
        description: "MD5 hash from upstream fact_evm_events for lineage tracing"
      - name: indexed_topic_count
        description: "Number of indexed topics in this event (array_size(topics) - 1), used for dimension table join"
      - name: event_name
        description: "Human-readable event name from dim_events_silver (e.g., 'Transfer', 'Approval', 'Swap')"
      - name: event_info
        description: "Event ABI information from dim_events_silver, used by the decode UDF"
      - name: pre_enrichment_hash
        description: "MD5 hash of upstream + dimension + UDF version (before UDF call). Used for pre-UDF filtering"
      - name: load_classification
        description: "Observability: how this row was loaded (NEW_CHAIN, NEW_EVENT, FORCED_CHAIN, FORCED_EVENT, EXISTING)"
      - name: has_override
        description: "Boolean flag: true when override_decoded_log is populated (bypasses UDF)"
      - name: override_event_type
        description: "Type of override when has_override is true (e.g., 'genesis_transfer', 'tip20_transfer')"
      - name: override_decoded_log
        description: "Pre-computed decoded log variant. Used instead of UDF result when has_override is true"
      - name: decoded_log
        description: "The decoded event log as a variant. From override_decoded_log when has_override, otherwise from UDF"
      - name: decoded_log_status
        description: "Boolean indicating if decoding was successful. True for overrides, from UDF result otherwise"
      - name: source_row_hash
        description: "Final MD5 hash including pre_enrichment_hash + decoded output. Used for incremental change detection"
        tests:
          - not_null
      - name: is_token_transfer
        description: "Computed boolean: true for Transfer events with non-empty data, or Issue/Redeem events"
      - name: processed_at
        description: "Timestamp when this row was processed by the dbt run"
      - name: dbt_invocation_id
        description: "Unique dbt invocation ID for lineage and debugging"

  # ===========================================================================
  # fact_evm_standardized_token_transfers
  # ===========================================================================
  - name: fact_evm_standardized_token_transfers
    description: >
      Tier 1 of the 3-tier token transfer pipeline. Extracts and standardizes Transfer,
      Issue, and Redeem events from decoded events. Normalizes from/to addresses and
      amounts across event types. Detects mint/burn patterns (zero address, Issue/Redeem).
      No pricing, no classification.
    config:
      materialized: incremental
      unique_key: [transaction_hash, event_index, artemis_chain_id]
      incremental_strategy: merge
      database: CORE
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - event_index
            - artemis_chain_id
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
    columns:
      - name: block_timestamp
        description: "UTC timestamp when the block was produced by validators/miners"
        tests:
          - not_null
      - name: block_date
        description: "Date extracted from block_timestamp for clustering and optimized joins"
        tests:
          - not_null
      - name: block_number
        description: "Sequential counter representing the position of a block in the blockchain since genesis (block 0)"
        tests:
          - not_null
      - name: transaction_hash
        description: "Unique 66-character identifier for the transaction (0x + 64 hex chars)"
        tests:
          - not_null
      - name: transaction_index
        description: "Zero-indexed position of the transaction within its block"
      - name: event_index
        description: "Zero-based sequential position of the event within the transaction's execution"
        tests:
          - not_null
      - name: trace_index
        description: "Always -1 for token transfers (they come from events, not traces)"
      - name: contract_address
        description: "Token contract address that emitted the Transfer/Issue/Redeem event (normalized to lowercase)"
      - name: from_address
        description: "Standardized sender address (lowercase). Zero address for Issue events, decoded log 'from' for Transfer"
      - name: to_address
        description: "Standardized recipient address (lowercase). Zero address for Redeem events, decoded log 'to' for Transfer"
      - name: amount_raw
        description: "Raw transfer amount in smallest token unit (wei/satoshi). Validated as non-null and positive"
      - name: is_mint
        description: "Boolean: true for Issue events or Transfer from zero address (standard ERC-20 mint)"
      - name: is_burn
        description: "Boolean: true for Redeem events or Transfer to zero address (standard ERC-20 burn)"
      - name: event_name
        description: "Original event name for debugging/auditing (Transfer, Issue, or Redeem)"
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
      - name: source_system
        description: "Source data provider identifier (e.g., 'flipside', 'dune', 'goldsky')"
      - name: ingested_at
        description: "Timestamp when the record was first ingested into Bronze layer (never changes after initial load)"
      - name: source_row_hash
        description: "Standardized hash: upstream decoded_events hash + standardization fields. No pricing or classification"
        tests:
          - not_null

  # ===========================================================================
  # fact_evm_classified_token_transfers
  # ===========================================================================
  - name: fact_evm_classified_token_transfers
    description: >
      Tier 2 of the 3-tier token transfer pipeline. Adds protocol contract classification
      to standardized transfers. Classifies from/to addresses using gold_protocol_contracts
      dimension (treasury, bridge, token types). Computes transfer_classification
      (mint, burn, reserve_release, reserve_deposit, bridge_inflow, bridge_outflow, transfer)
      and supply impact flags. No pricing.
    config:
      materialized: incremental
      unique_key: [transaction_hash, event_index, artemis_chain_id]
      incremental_strategy: merge
      database: CORE
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - event_index
            - artemis_chain_id
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
    columns:
      - name: block_timestamp
        description: "UTC timestamp when the block was produced by validators/miners"
        tests:
          - not_null
      - name: block_date
        description: "Date extracted from block_timestamp for clustering and optimized joins"
        tests:
          - not_null
      - name: block_number
        description: "Sequential counter representing the position of a block in the blockchain since genesis (block 0)"
        tests:
          - not_null
      - name: transaction_hash
        description: "Unique 66-character identifier for the transaction (0x + 64 hex chars)"
        tests:
          - not_null
      - name: transaction_index
        description: "Zero-indexed position of the transaction within its block"
      - name: event_index
        description: "Zero-based sequential position of the event within the transaction's execution"
        tests:
          - not_null
      - name: trace_index
        description: "Always -1 for token transfers (they come from events, not traces)"
      - name: contract_address
        description: "Token contract address that emitted the event (normalized to lowercase)"
      - name: from_address
        description: "Standardized sender address (lowercase)"
      - name: to_address
        description: "Standardized recipient address (lowercase)"
      - name: amount_raw
        description: "Raw transfer amount in smallest token unit (wei/satoshi)"
      - name: is_mint
        description: "Boolean: true for Issue events or Transfer from zero address"
      - name: is_burn
        description: "Boolean: true for Redeem events or Transfer to zero address"
      - name: is_from_reserve_address
        description: "Boolean: true if from_address is a treasury or bridge for this specific token (matched via parent_contract_address)"
      - name: is_to_reserve_address
        description: "Boolean: true if to_address is a treasury or bridge for this specific token (matched via parent_contract_address)"
      - name: from_address_type
        description: "Classification of from_address from protocol_contracts: 'treasury', 'bridge', 'token', or NULL"
      - name: from_address_subtype
        description: "More specific classification of from_address: 'reserve', 'canonical', 'wormhole', etc."
      - name: to_address_type
        description: "Classification of to_address from protocol_contracts: 'treasury', 'bridge', 'token', or NULL"
      - name: to_address_subtype
        description: "More specific classification of to_address: 'reserve', 'canonical', 'wormhole', etc."
      - name: transfer_classification
        description: "Enhanced classification: mint, burn, reserve_release, reserve_deposit, bridge_inflow, bridge_outflow, or transfer"
        tests:
          - accepted_values:
              values: ['mint', 'burn', 'reserve_release', 'reserve_deposit', 'bridge_inflow', 'bridge_outflow', 'transfer']
              config:
                severity: error
      - name: is_supply_increase_mint
        description: "Boolean: true mint (increases total supply). Same as is_mint"
      - name: is_supply_increase_release
        description: "Boolean: reserve release (increases circulating supply). Same as is_from_reserve_address"
      - name: is_supply_decrease_burn
        description: "Boolean: true burn (decreases total supply). Same as is_burn"
      - name: is_supply_decrease_deposit
        description: "Boolean: reserve deposit (decreases circulating supply). Same as is_to_reserve_address"
      - name: event_name
        description: "Original event name for debugging/auditing (Transfer, Issue, or Redeem)"
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
      - name: source_system
        description: "Source data provider identifier (e.g., 'flipside', 'dune', 'goldsky')"
      - name: ingested_at
        description: "Timestamp when the record was first ingested into Bronze layer (never changes after initial load)"
      - name: source_row_hash
        description: "Classified hash: standardized hash + classification fields. No pricing included"
        tests:
          - not_null

  # ===========================================================================
  # fact_evm_enriched_token_transfers
  # ===========================================================================
  - name: fact_evm_enriched_token_transfers
    description: >
      Tier 3 (final) of the 3-tier token transfer pipeline. Adds pricing enrichment
      to classified transfers. Joins to daily_token_prices_by_chain for amount_usd,
      price_usd, decimals, and symbol. This is the complete, production-ready token
      transfer table for downstream consumption.
    config:
      materialized: incremental
      unique_key: [transaction_hash, event_index, artemis_chain_id]
      incremental_strategy: merge
      database: CORE
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - event_index
            - artemis_chain_id
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
      - dbt_utils.expression_is_true:
          expression: "sum(case when price_usd = 0 then 1 else 0 end)::float / nullif(count(*), 0) < 0.5"
          config:
            severity: warn
            description: "More than 50% of token transfers have zero price - check pricing join"
    columns:
      - name: block_timestamp
        description: "UTC timestamp when the block was produced by validators/miners"
        tests:
          - not_null
      - name: block_date
        description: "Date extracted from block_timestamp for clustering and optimized joins"
        tests:
          - not_null
      - name: block_number
        description: "Sequential counter representing the position of a block in the blockchain since genesis (block 0)"
        tests:
          - not_null
      - name: transaction_hash
        description: "Unique 66-character identifier for the transaction (0x + 64 hex chars)"
        tests:
          - not_null
      - name: transaction_index
        description: "Zero-indexed position of the transaction within its block"
      - name: event_index
        description: "Zero-based sequential position of the event within the transaction's execution"
        tests:
          - not_null
      - name: trace_index
        description: "Always -1 for token transfers (they come from events, not traces)"
      - name: contract_address
        description: "Token contract address that emitted the event (normalized to lowercase)"
      - name: from_address
        description: "Standardized sender address (lowercase)"
      - name: to_address
        description: "Standardized recipient address (lowercase)"
      - name: amount_raw
        description: "Raw transfer amount in smallest token unit (wei/satoshi)"
      - name: amount_native
        description: "Transfer amount converted to native token units using decimals from pricing dimension"
      - name: amount_usd
        description: "Transfer amount in USD (amount_native * price_usd). 0 when price is unavailable"
      - name: price_usd
        description: "Token price in USD from daily_token_prices_by_chain. 0 if no price found (unpriced token)"
        tests:
          - not_null:
              config:
                severity: warn
                warn_if: ">= 1"
                error_if: ">= 1000000"
      - name: token_symbol
        description: "Token symbol from pricing dimension (e.g., 'USDT', 'USDC'). 'UNMAPPED' if not found"
      - name: transfer_type
        description: "Always 'token' for this table. Used for UNION compatibility with native transfers"
      - name: is_mint
        description: "Boolean: true for Issue events or Transfer from zero address"
      - name: is_burn
        description: "Boolean: true for Redeem events or Transfer to zero address"
      - name: is_from_reserve_address
        description: "Boolean: true if from_address is a treasury or bridge for this specific token"
      - name: is_to_reserve_address
        description: "Boolean: true if to_address is a treasury or bridge for this specific token"
      - name: from_address_type
        description: "Classification of from_address: 'treasury', 'bridge', 'token', or NULL"
      - name: from_address_subtype
        description: "More specific classification of from_address"
      - name: to_address_type
        description: "Classification of to_address: 'treasury', 'bridge', 'token', or NULL"
      - name: to_address_subtype
        description: "More specific classification of to_address"
      - name: transfer_classification
        description: "Enhanced classification: mint, burn, reserve_release, reserve_deposit, bridge_inflow, bridge_outflow, or transfer"
      - name: is_supply_increase_mint
        description: "Boolean: true mint (increases total supply)"
      - name: is_supply_increase_release
        description: "Boolean: reserve release (increases circulating supply)"
      - name: is_supply_decrease_burn
        description: "Boolean: true burn (decreases total supply)"
      - name: is_supply_decrease_deposit
        description: "Boolean: reserve deposit (decreases circulating supply)"
      - name: event_name
        description: "Original event name for debugging/auditing (Transfer, Issue, or Redeem)"
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
      - name: source_system
        description: "Source data provider identifier (e.g., 'flipside', 'dune', 'goldsky')"
      - name: ingested_at
        description: "Timestamp when the record was first ingested into Bronze layer (never changes after initial load)"
      - name: source_row_hash
        description: "Enriched hash: all 3 tiers combined (standardized + classified + pricing). Used for incremental change detection"
        tests:
          - not_null

  # ===========================================================================
  # fact_evm_native_transfers
  # ===========================================================================
  - name: fact_evm_native_transfers
    description: >
      EVM native token transfers (ETH, KLAY, etc.) enriched with pricing data.
      Extracts native transfers from three sources: traces (internal transfers),
      transactions (value transfers), and gas fees. Enriches with pricing from
      daily_token_prices_by_chain using gas_token_coingecko_id from dim_chains.
      Includes classification columns (all false/null) for UNION compatibility
      with fact_evm_enriched_token_transfers.
    config:
      materialized: incremental
      unique_key: [transaction_hash, trace_index, artemis_chain_id]
      incremental_strategy: merge
      database: CORE
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - trace_index
            - artemis_chain_id
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
    columns:
      - name: block_timestamp
        description: "UTC timestamp when the block was produced by validators/miners"
        tests:
          - not_null
      - name: block_date
        description: "Date extracted from block_timestamp for clustering and optimized joins"
        tests:
          - not_null
      - name: block_number
        description: "Sequential counter representing the position of a block in the blockchain since genesis (block 0)"
        tests:
          - not_null
      - name: transaction_hash
        description: "Unique 66-character identifier for the transaction (0x + 64 hex chars)"
        tests:
          - not_null
      - name: transaction_index
        description: "Zero-indexed position of the transaction within its block"
      - name: event_index
        description: "Always -1 for native transfers (they come from traces/transactions, not events)"
      - name: trace_index
        description: "Trace index for trace-sourced transfers, -1 for gas fees and transaction value transfers"
        tests:
          - not_null
      - name: contract_address
        description: "Synthetic native token address from dim_chains (e.g., 'eip155:1:native' for Ethereum ETH)"
      - name: from_address
        description: "Address sending native token (normalized to lowercase)"
      - name: to_address
        description: "Address receiving native token (normalized to lowercase)"
      - name: amount_raw
        description: "Transfer amount in smallest unit (Wei for ETH). Always positive and > 0"
      - name: amount_native
        description: "Transfer amount in native token units (e.g., ETH). Converted from Wei using chain-specific decimals"
      - name: amount_usd
        description: "Transfer amount in USD (amount_raw * price). Uses CoinGecko price or fallback_price for genesis"
      - name: price_usd
        description: "Native token price in USD. From CoinGecko via gas_token_coingecko_id, or fallback_price for genesis"
      - name: token_symbol
        description: "Native token symbol from dim_chains (e.g., 'ETH', 'KLAY'). 'UNKNOWN' if not found"
      - name: transfer_type
        description: "Always 'native' for this table. Used for UNION compatibility with token transfers"
      - name: is_mint
        description: "Always false for native transfers (mints only apply to token transfers)"
      - name: is_burn
        description: "Always false for native transfers (burns only apply to token transfers)"
      - name: is_from_reserve_address
        description: "Always false for native transfers (classification only applies to token transfers)"
      - name: is_to_reserve_address
        description: "Always false for native transfers (classification only applies to token transfers)"
      - name: from_address_type
        description: "Always NULL for native transfers (classification only applies to token transfers)"
      - name: from_address_subtype
        description: "Always NULL for native transfers (classification only applies to token transfers)"
      - name: to_address_type
        description: "Always NULL for native transfers (classification only applies to token transfers)"
      - name: to_address_subtype
        description: "Always NULL for native transfers (classification only applies to token transfers)"
      - name: transfer_classification
        description: "Always NULL for native transfers (classification only applies to token transfers)"
      - name: is_supply_increase_mint
        description: "Always false for native transfers"
      - name: is_supply_increase_release
        description: "Always false for native transfers"
      - name: is_supply_decrease_burn
        description: "Always false for native transfers"
      - name: is_supply_decrease_deposit
        description: "Always false for native transfers"
      - name: event_name
        description: "Always NULL for native transfers (they do not originate from events)"
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
      - name: source_system
        description: "Source data provider identifier (e.g., 'flipside', 'dune', 'goldsky')"
      - name: ingested_at
        description: "Timestamp when the record was first ingested into Bronze layer (never changes after initial load)"
      - name: source_row_hash
        description: "Enriched hash: upstream trace/tx hash + pricing fields. Used for incremental change detection"
        tests:
          - not_null

  # ===========================================================================
  # fact_evm_transfers
  # ===========================================================================
  - name: fact_evm_transfers
    description: >
      Unified EVM transfers combining token and native transfers. UNION ALL of
      fact_evm_enriched_token_transfers and fact_evm_native_transfers. Adds
      address validation flags (is_valid_from_address, is_valid_to_address) and
      balance validity flag (is_valid_for_balances) used by downstream
      credits/debits tables.
    config:
      materialized: incremental
      unique_key: [transaction_hash, event_index, trace_index, artemis_chain_id]
      incremental_strategy: merge
      database: CORE
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - event_index
            - trace_index
            - artemis_chain_id
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
    columns:
      - name: block_timestamp
        description: "UTC timestamp when the block was produced by validators/miners"
        tests:
          - not_null
      - name: block_date
        description: "Date extracted from block_timestamp for clustering and optimized joins"
        tests:
          - not_null
      - name: block_number
        description: "Sequential counter representing the position of a block in the blockchain since genesis (block 0)"
        tests:
          - not_null
      - name: transaction_hash
        description: "Unique 66-character identifier for the transaction (0x + 64 hex chars)"
        tests:
          - not_null
      - name: transaction_index
        description: "Zero-indexed position of the transaction within its block"
      - name: event_index
        description: "Event index for token transfers, -1 for native transfers"
        tests:
          - not_null
      - name: trace_index
        description: "Trace index for native trace transfers, -1 for token transfers and gas fees/tx transfers"
        tests:
          - not_null
      - name: contract_address
        description: "Token contract address for token transfers, synthetic native address for native transfers"
      - name: from_address
        description: "Sender address (normalized to lowercase)"
      - name: to_address
        description: "Recipient address (normalized to lowercase)"
      - name: amount_raw
        description: "Transfer amount in smallest unit (wei/satoshi)"
      - name: amount_native
        description: "Transfer amount in native token units"
      - name: amount_usd
        description: "Transfer amount in USD"
      - name: price_usd
        description: "Token/native price in USD. 0 if no price found"
      - name: token_symbol
        description: "Token symbol (e.g., 'USDT', 'ETH'). 'UNMAPPED' or 'UNKNOWN' if not found"
      - name: transfer_type
        description: "Type of transfer: 'token' or 'native'"
        tests:
          - accepted_values:
              values: ['token', 'native']
              config:
                severity: error
      - name: is_mint
        description: "Boolean: true for token mints (from zero address or Issue event). Always false for native"
      - name: is_burn
        description: "Boolean: true for token burns (to zero address or Redeem event). Always false for native"
      - name: is_from_reserve_address
        description: "Boolean: true if from_address is a reserve for this token. Always false for native"
      - name: is_to_reserve_address
        description: "Boolean: true if to_address is a reserve for this token. Always false for native"
      - name: from_address_type
        description: "Classification of from_address: 'treasury', 'bridge', 'token', or NULL"
      - name: from_address_subtype
        description: "More specific classification of from_address"
      - name: to_address_type
        description: "Classification of to_address: 'treasury', 'bridge', 'token', or NULL"
      - name: to_address_subtype
        description: "More specific classification of to_address"
      - name: transfer_classification
        description: "Transfer classification for token transfers, NULL for native transfers"
      - name: is_supply_increase_mint
        description: "Boolean: true for mints that increase total supply"
      - name: is_supply_increase_release
        description: "Boolean: true for reserve releases that increase circulating supply"
      - name: is_supply_decrease_burn
        description: "Boolean: true for burns that decrease total supply"
      - name: is_supply_decrease_deposit
        description: "Boolean: true for reserve deposits that decrease circulating supply"
      - name: event_name
        description: "Event name for token transfers (Transfer, Issue, Redeem). NULL for native"
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
      - name: source_system
        description: "Source data provider identifier (e.g., 'flipside', 'dune', 'goldsky')"
      - name: ingested_at
        description: "Timestamp when the record was first ingested into Bronze layer (never changes after initial load)"
      - name: source_row_hash
        description: "Hash from upstream (enriched token or native transfers). Used for incremental change detection"
        tests:
          - not_null
      - name: is_valid_from_address
        description: "Boolean: true if from_address is not a burn/null/system address. Used by debits table for filtering"
      - name: is_valid_to_address
        description: "Boolean: true if to_address is not a burn/null/system address. Used by credits table for filtering"
      - name: is_valid_for_balances
        description: "Boolean: true if amount_raw > 0 and block_date < today. Used by credits/debits for filtering"

  # ===========================================================================
  # fact_evm_address_credits
  # ===========================================================================
  - name: fact_evm_address_credits
    description: >
      EVM address credit flows (inbound transfers). Tracks all value flowing INTO
      addresses across all EVM chains. Derived from fact_evm_transfers filtered by
      is_valid_to_address and is_valid_for_balances. Consumed by
      agg_evm_address_balances for running balance calculations.
    config:
      materialized: incremental
      unique_key: [transaction_hash, event_index, trace_index, artemis_chain_id, address, contract_address]
      incremental_strategy: merge
      database: CORE
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - event_index
            - trace_index
            - artemis_chain_id
            - address
            - contract_address
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
    columns:
      - name: block_timestamp
        description: "UTC timestamp when the block was produced by validators/miners"
        tests:
          - not_null
      - name: block_date
        description: "Date extracted from block_timestamp for clustering and optimized joins"
        tests:
          - not_null
      - name: block_number
        description: "Sequential counter representing the position of a block in the blockchain since genesis (block 0)"
        tests:
          - not_null
      - name: transaction_hash
        description: "Unique 66-character identifier for the transaction (0x + 64 hex chars)"
        tests:
          - not_null
      - name: transaction_index
        description: "Zero-indexed position of the transaction within its block"
      - name: event_index
        description: "Event index for traceability back to original transfer. Not used in balance calculations"
        tests:
          - not_null
      - name: trace_index
        description: "Trace index for traceability back to original transfer. Not used in balance calculations"
        tests:
          - not_null
      - name: address
        description: "Recipient address (to_address from upstream transfer). The address receiving the credit"
        tests:
          - not_null
      - name: contract_address
        description: "Token or native contract address identifying the asset being transferred"
        tests:
          - not_null
      - name: credit_raw
        description: "Positive credit amount in smallest unit (wei/satoshi)"
      - name: credit_native
        description: "Positive credit amount in native token units"
      - name: credit_usd
        description: "Positive credit amount in USD"
      - name: token_symbol
        description: "Token symbol (e.g., 'USDT', 'ETH')"
      - name: transfer_type
        description: "Type of transfer: 'token' or 'native'"
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
      - name: source_system
        description: "Source data provider identifier (e.g., 'flipside', 'dune', 'goldsky')"
      - name: ingested_at
        description: "Timestamp when the record was first ingested into Bronze layer (never changes after initial load)"
      - name: source_row_hash
        description: "Hash propagated from upstream fact_evm_transfers for downstream incremental detection"
        tests:
          - not_null

  # ===========================================================================
  # fact_evm_address_debits
  # ===========================================================================
  - name: fact_evm_address_debits
    description: >
      EVM address debit flows (outbound transfers). Tracks all value flowing OUT OF
      addresses across all EVM chains. Derived from fact_evm_transfers filtered by
      is_valid_from_address and is_valid_for_balances. Amounts are negated (debit_raw,
      debit_native, debit_usd are negative). Consumed by agg_evm_address_balances
      for running balance calculations.
    config:
      materialized: incremental
      unique_key: [transaction_hash, event_index, trace_index, artemis_chain_id, address, contract_address]
      incremental_strategy: merge
      database: CORE
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - event_index
            - trace_index
            - artemis_chain_id
            - address
            - contract_address
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
    columns:
      - name: block_timestamp
        description: "UTC timestamp when the block was produced by validators/miners"
        tests:
          - not_null
      - name: block_date
        description: "Date extracted from block_timestamp for clustering and optimized joins"
        tests:
          - not_null
      - name: block_number
        description: "Sequential counter representing the position of a block in the blockchain since genesis (block 0)"
        tests:
          - not_null
      - name: transaction_hash
        description: "Unique 66-character identifier for the transaction (0x + 64 hex chars)"
        tests:
          - not_null
      - name: transaction_index
        description: "Zero-indexed position of the transaction within its block"
      - name: event_index
        description: "Event index for traceability back to original transfer. Not used in balance calculations"
        tests:
          - not_null
      - name: trace_index
        description: "Trace index for traceability back to original transfer. Not used in balance calculations"
        tests:
          - not_null
      - name: address
        description: "Sender address (from_address from upstream transfer). The address being debited"
        tests:
          - not_null
      - name: contract_address
        description: "Token or native contract address identifying the asset being transferred"
        tests:
          - not_null
      - name: debit_raw
        description: "Negative debit amount in smallest unit (wei/satoshi). Negated from upstream amount_raw"
      - name: debit_native
        description: "Negative debit amount in native token units. Negated from upstream amount_native"
      - name: debit_usd
        description: "Negative debit amount in USD. Negated from upstream amount_usd"
      - name: token_symbol
        description: "Token symbol (e.g., 'USDT', 'ETH')"
      - name: transfer_type
        description: "Type of transfer: 'token' or 'native'"
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
      - name: source_system
        description: "Source data provider identifier (e.g., 'flipside', 'dune', 'goldsky')"
      - name: ingested_at
        description: "Timestamp when the record was first ingested into Bronze layer (never changes after initial load)"
      - name: source_row_hash
        description: "Hash propagated from upstream fact_evm_transfers for downstream incremental detection"
        tests:
          - not_null

  # ===========================================================================
  # agg_evm_address_balances
  # ===========================================================================
  - name: agg_evm_address_balances
    description: >
      EVM address token balances over time (aggregate/derived). Calculates running
      balance from credits and debits using window functions. Includes address
      classification from gold_protocol_contracts for circulating supply tracking
      (treasury/bridge addresses are flagged, with circulating balance set to 0
      for reserve addresses).
    config:
      materialized: incremental
      unique_key: [address, contract_address, block_date, artemis_chain_id]
      incremental_strategy: merge
      database: CORE
      schema: EVM
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - address
            - contract_address
            - block_date
            - artemis_chain_id
          config:
            severity: error
      - dbt_utils.recency:
          datepart: day
          field: block_date
          interval: 3
          config:
            severity: warn
    columns:
      - name: block_date
        description: "Date granularity for the balance snapshot (one row per address per token per chain per day)"
        tests:
          - not_null
      - name: block_number
        description: "Block number associated with the balance calculation"
        tests:
          - not_null
      - name: contract_address
        description: "Token or native contract address identifying the asset"
        tests:
          - not_null
      - name: address
        description: "The address holding the balance"
        tests:
          - not_null
      - name: artemis_chain_id
        description: "Immutable Artemis chain ID for PK/FK relationships (e.g., 'eip155:1' for Ethereum)"
        tests:
          - not_null
      - name: vm_type
        description: "Chain-defined VM type from dimension table - always 'evm' for these tables"
      - name: balance_raw
        description: "Running balance in smallest unit (wei/satoshi). Sum of all credits and debits through this date"
      - name: balance_native
        description: "Running balance in native token units. Sum of all credits and debits through this date"
      - name: balance_usd
        description: "Running balance in USD. Sum of all credits and debits through this date (historical pricing)"
      - name: address_type
        description: "Classification from protocol_contracts: 'treasury', 'bridge', 'token', or NULL (regular user)"
      - name: address_subtype
        description: "More specific classification from protocol_contracts"
      - name: is_reserve_for_this_token
        description: "Boolean: true if this address is a treasury/bridge reserve for this specific token"
      - name: balance_circulating_native
        description: "Circulating balance in native units. 0 for reserve addresses, balance_native for all others"
      - name: balance_circulating_usd
        description: "Circulating balance in USD. 0 for reserve addresses, balance_usd for all others"
      - name: address_prefix
        description: "First 5 characters of the address for anonymization and grouping"
```

## Verification Checklist

Run all commands from `~/dbt/nextgen_dbt/`.

### Step 1: Validate YAML syntax
- [ ] `dbt parse` -- confirms both schema.yml files parse without errors

### Step 2: Run tests for `models/chains/evm/all/` models
- [ ] `dbt test -s fact_evm_blocks` -- uniqueness on (block_number, artemis_chain_id), not_null on key columns, recency
- [ ] `dbt test -s fact_evm_events` -- uniqueness on (transaction_hash, event_index, artemis_chain_id), not_null, recency
- [ ] `dbt test -s fact_evm_traces` -- uniqueness on (transaction_hash, trace_index, artemis_chain_id), not_null, recency
- [ ] `dbt test -s fact_evm_transactions` -- uniqueness on (transaction_hash, artemis_chain_id), not_null, recency

### Step 3: Run tests for `models/core/evm/` models
- [ ] `dbt test -s fact_evm_decoded_events` -- uniqueness, not_null, recency
- [ ] `dbt test -s fact_evm_standardized_token_transfers` -- uniqueness, not_null, recency
- [ ] `dbt test -s fact_evm_classified_token_transfers` -- uniqueness, not_null, accepted_values on transfer_classification, recency
- [ ] `dbt test -s fact_evm_enriched_token_transfers` -- uniqueness, not_null, recency, pricing sanity check
- [ ] `dbt test -s fact_evm_native_transfers` -- uniqueness, not_null, recency
- [ ] `dbt test -s fact_evm_transfers` -- uniqueness on (tx_hash, event_index, trace_index, chain_id), not_null, accepted_values on transfer_type, recency
- [ ] `dbt test -s fact_evm_address_credits` -- uniqueness on 6-column key, not_null, recency
- [ ] `dbt test -s fact_evm_address_debits` -- uniqueness on 6-column key, not_null, recency
- [ ] `dbt test -s agg_evm_address_balances` -- uniqueness on (address, contract_address, block_date, chain_id), not_null, recency

### Step 4: Run all tests together
- [ ] `dbt test -s fact_evm_blocks fact_evm_events fact_evm_traces fact_evm_transactions fact_evm_decoded_events fact_evm_standardized_token_transfers fact_evm_classified_token_transfers fact_evm_enriched_token_transfers fact_evm_native_transfers fact_evm_transfers fact_evm_address_credits fact_evm_address_debits agg_evm_address_balances`

### Step 5: Verify test count
- [ ] Confirm the total number of tests matches expectations:
  - **4 models in `chains/evm/all/`**: 4 unique_combination tests + 4 recency tests + ~40 not_null tests = ~48 tests
  - **9 models in `core/evm/`**: 9 unique_combination tests + 9 recency tests + ~75 not_null tests + 1 accepted_values + 1 expression_is_true + 1 accepted_values = ~96 tests
  - **Total: ~144 tests**

## Test Rationale

### Tests Included

| Test Type | Purpose | Applied To |
|-----------|---------|------------|
| `dbt_utils.unique_combination_of_columns` | Validates the unique_key constraint matches the model config | Every model (matches `unique_key` in config) |
| `not_null` | Validates key columns are never null | Unique key columns, `block_date`, `artemis_chain_id`, `chain`, `vm_type`, `source_system`, `source_row_hash` |
| `dbt_utils.recency` | Validates data freshness (data within last 3 days) | Every model (warns if stale) |
| `accepted_values` | Validates enum columns contain only expected values | `transfer_type` (token/native), `transfer_classification` (7 values) |
| `dbt_utils.expression_is_true` | Validates pricing join health | `fact_evm_enriched_token_transfers` (warns if >50% zero price) |

### Severity Levels

| Test | Severity | Rationale |
|------|----------|-----------|
| Unique combination | `error` | Data integrity violation -- duplicates corrupt downstream |
| Not null on unique keys | `error` (default) | NULL in unique key breaks merge strategy |
| Not null on `price_usd` | `warn` | Unpriced tokens are expected; mass NULLs indicate a problem |
| Recency | `warn` | Stale data is a warning, not a blocker (pipeline may be catching up) |
| Accepted values | `error` | Unexpected enum values indicate logic bugs |
| Expression (pricing) | `warn` | High zero-price rate is a signal to investigate, not a hard failure |

## What NOT To Do

- **Do NOT add tests that would fail on empty dev schemas** -- All tests run against production tables (GOLD.EVM, CORE.EVM). The `dbt_utils.recency` test uses `warn` severity so it does not block runs on empty dev schemas.
- **Do NOT add relationship tests** -- Those are Phase 6 (cross-model referential integrity).
- **Do NOT add row-count tests** -- Row counts vary by chain and time; they are fragile and not useful for schema validation.
- **Do NOT add `data_type` assertions in schema.yml** -- dbt schema.yml `data_type` fields are documentation-only for Snowflake; they do not enforce types. Column types are enforced by the SQL itself.
- **Do NOT modify any model SQL files** -- This phase is schema/test-only. No logic changes.
- **Do NOT add tests on columns that are legitimately nullable** -- Many columns (e.g., `builder_name`, `to_address`, `blob_gas_used`) are NULL for certain chains or transaction types. Only test not_null on columns that must always be populated.
