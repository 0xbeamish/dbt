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
    chain='base',
    facilitator_chains=['base'],
    launch_date='2025-05-01',
    events_config={
        'type': 'ref',
        'name': 'fact_base_events',
        'tx_hash_col': 'transaction_hash',
        'topic_filter_col': 'topic_zero',
        'topic_filter_op': '='
    },
    transactions_config={
        'type': 'ref',
        'name': 'fact_base_transactions_v2'
    },
    token_transfers_config={
        'type': 'ref',
        'name': 'fact_base_token_transfers',
        'tx_hash_col': 'transaction_hash',
        'amount_col': 'amount_native',
        'from_address_col': 'from_address',
        'event_index_col': none
    },
    token_prices_model='int_x402_token_prices_base',
    token_metadata_config={
        'type': 'source',
        'name': ['BASE_FLIPSIDE', 'dim_contracts']
    }
) }}
