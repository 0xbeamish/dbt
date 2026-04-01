{#
    Gold schema definitions — the single source of truth for Gold layer column lists.

    Each VM type (evm, svm, etc.) defines column lists per fact type.
    Gold models call {{ gold_columns('evm', 'transactions') }} to get the column list.

    To modify a Gold schema: edit THIS file. All Gold models pick up the change automatically.
    To add a new VM type: add a new key to the schema dict below.

    Related: macros/sql_operations/gold_columns.sql (the lookup macro)
    See: documentation/migration_validation_reports/l1_fee_gold_schema_analysis.md
    See: documentation/migration_validation_reports/unified_evm_architecture_evaluation.md

    Blocks: 26 columns (slim schema). Non-universal columns moved to additional_chain_metadata at Bronze:
    - consensus: difficulty, total_difficulty, mix_hash, sha3_uncles, uncle_blocks,
                 parent_beacon_block_root, withdrawals, withdrawals_root, requests_hash
    - blobs: blob_gas_used, excess_blob_gas
    - builder_enrichment: builder_name, builder_censors, builder_entity, builder_category (Ethereum only)
    See: documentation/planning/blocks_schema_refactor_for_macro/01_define_slim_blocks_schema.md
#}

{% macro gold_schema() %}
  {% set schema = {
    'evm': {
      'transactions': [
        'block_number',
        'block_timestamp',
        'block_date',
        'transaction_hash',
        'from_address',
        'to_address',
        'origin_function_signature',
        'value',
        'tx_fee',
        'tx_succeeded',
        'gas_used',
        'effective_gas_price',
        'transaction_index',
        'chain',
        'artemis_chain_id',
        'tx_type',
        'gas_price',
        'max_fee_per_gas',
        'max_priority_fee_per_gas',
        'value_precise_raw',
        'additional_chain_metadata',
        'input_data',
        'ingested_at',
        'source_row_hash'
      ],
      'blocks': [
        'block_number',
        'block_hash',
        'block_timestamp',
        'block_date',
        'transaction_count',
        'size',
        'miner',
        'extra_data',
        'parent_hash',
        'logs_bloom',
        'nonce',
        'gas_used',
        'gas_limit',
        'base_fee_per_gas',
        'receipts_root',
        'state_root',
        'transactions_root',
        'block_burn',
        'additional_chain_metadata',
        'artemis_chain_id',
        'chain',
        'vm_type',
        'source_system',
        'ingested_at',
        'current_timestamp::timestamp_ntz as updated_at',
        'source_row_hash'
      ],
      'events': [
        'block_number',
        'block_timestamp',
        'block_date',
        'transaction_hash',
        'transaction_index',
        'event_index',
        'contract_address',
        'topics',
        'topic_0',
        'topic_1',
        'topic_2',
        'topic_3',
        'data',
        'event_removed',
        'origin_function_signature',
        'tx_succeeded',
        'topic_data',
        'tx_from_address',
        'tx_to_address',
        'additional_chain_metadata',
        'artemis_chain_id',
        'chain',
        'vm_type',
        'source_system',
        'ingested_at',
        'current_timestamp::timestamp_ntz as updated_at',
        'source_row_hash'
      ],
      'traces': [
        'block_number',
        'block_timestamp',
        'block_date',
        'transaction_hash',
        'transaction_index',
        'trace_index',
        'from_address',
        'to_address',
        'input',
        'output',
        'type',
        'identifier',
        'sub_traces',
        'value',
        'value_precise_raw',
        'value_precise',
        'value_hex',
        'gas',
        'gas_used',
        'tx_from_address',
        'tx_to_address',
        'origin_function_signature',
        'trace_succeeded',
        'error_reason',
        'revert_reason',
        'tx_succeeded',
        'additional_chain_metadata',
        'artemis_chain_id',
        'chain',
        'vm_type',
        'source_system',
        'ingested_at',
        'current_timestamp::timestamp_ntz as updated_at',
        'source_row_hash'
      ]
    },
    'cosmos': {
      'blocks': [
        'block_number',
        'block_hash',
        'block_timestamp',
        'block_date',
        'transaction_count',
        'proposer_address',
        'total_gas_used',
        'total_gas_wanted',
        'validators_hash',
        'consensus_hash',
        'app_hash',
        'data_hash',
        'last_block_hash',
        'additional_chain_metadata',
        'artemis_chain_id',
        'chain',
        'vm_type',
        'source_system',
        'ingested_at',
        'current_timestamp::timestamp_ntz as updated_at',
        'source_row_hash'
      ],
      'transactions': [
        'block_number',
        'block_timestamp',
        'block_date',
        'transaction_hash',
        'transaction_index',
        'gas_used',
        'gas_wanted',
        'fee',
        'fee_raw',
        'usd_fee',
        'fee_token_address',
        'fee_token_symbol',
        'tx_succeeded',
        'error_message',
        'code',
        'additional_chain_metadata',
        'artemis_chain_id',
        'chain',
        'vm_type',
        'source_system',
        'ingested_at',
        'source_row_hash'
      ],
      'events': [
        'block_number',
        'block_timestamp',
        'block_date',
        'transaction_hash',
        'transaction_index',
        'event_index',
        'event_type',
        'attributes',
        'event_sender',
        'event_recipient',
        'event_amount_raw',
        'event_action',
        'event_validator',
        'tx_succeeded',
        'additional_chain_metadata',
        'artemis_chain_id',
        'chain',
        'vm_type',
        'source_system',
        'ingested_at',
        'current_timestamp::timestamp_ntz as updated_at',
        'source_row_hash'
      ],
      'transfers': [
        'block_number',
        'block_timestamp',
        'block_date',
        'transaction_hash',
        'transaction_index',
        'event_index',
        'from_address',
        'to_address',
        'token_address',
        'token_name',
        'token_symbol',
        'amount_raw',
        'amount',
        'usd_value',
        'additional_chain_metadata',
        'artemis_chain_id',
        'chain',
        'vm_type',
        'source_system',
        'ingested_at',
        'source_row_hash'
      ]
    }
  } %}
  {# NOTE: Cosmos transfers are folded into events via additional_chain_metadata.decoded_event_data
     at the Silver layer (same pattern as Tempo TIP-20 transfers). The transfers schema is retained
     above for potential future use but is not currently referenced by any Gold or unified models. #}
  {{ return(schema) }}
{% endmacro %}
