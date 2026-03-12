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
    chain='polygon',
    facilitator_chains=['polygon', 'base'],
    launch_date='2025-05-01',
    events_config={
        'type': 'ref',
        'name': 'fact_polygon_events',
        'tx_hash_col': 'transaction_hash',
        'topic_filter_col': 'topic_zero',
        'topic_filter_op': '='
    },
    transactions_config={
        'type': 'ref',
        'name': 'fact_polygon_transactions_v2'
    },
    token_transfers_config={
        'type': 'source',
        'name': ['POLYGON_FLIPSIDE', 'ez_token_transfers'],
        'event_index_col': 'event_index'
    },
    token_prices_model='int_x402_token_prices_polygon',
    token_metadata_config={
        'type': 'source',
        'name': ['POLYGON_FLIPSIDE', 'dim_contracts']
    }
) }}
