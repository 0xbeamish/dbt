{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        incremental_strategy="merge",
        snowflake_warehouse="X402_SM",
        cluster_by=["date", "facilitator_address"],
        on_schema_change="append_new_columns"
    )
}}

{{ fact_x402_evm_txns(
    chain='sei',
    facilitator_chains=['sei'],
    launch_date='2025-11-08',
    events_config={
        'type': 'ref',
        'name': 'fact_sei_events',
        'tx_hash_col': 'transaction_hash',
        'topic_filter_col': 'topic_zero',
        'topic_filter_op': '='
    },
    transactions_config={
        'type': 'source',
        'name': ['sei_dune', 'transactions'],
        'tx_hash_col': 'hash_hex',
        'from_address_col': 'from_hex',
        'block_timestamp_col': 'block_time'
    },
    token_transfers_config={
        'type': 'ref',
        'name': 'fact_sei_evm_token_transfers',
        'tx_hash_col': 'transaction_hash',
        'amount_col': 'amount_native',
        'from_address_col': 'from_address',
        'event_index_col': 'event_index'
    },
    token_prices_model='int_x402_token_prices_sei',
    token_metadata_config={
        'type': 'ref',
        'name': 'fact_sei_stablecoin_contracts',
        'address_col': 'contract_address'
    }
) }}
