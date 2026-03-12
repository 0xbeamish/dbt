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
    chain='arbitrum',
    facilitator_chains=['arbitrum'],
    launch_date='2025-10-21',
    events_config={
        'type': 'source',
        'name': ['ARBITRUM_FLIPSIDE', 'fact_event_logs']
    },
    transactions_config={
        'type': 'source',
        'name': ['ARBITRUM_FLIPSIDE', 'fact_transactions']
    },
    token_transfers_config={
        'type': 'source',
        'name': ['ARBITRUM_FLIPSIDE', 'ez_token_transfers'],
        'event_index_col': 'event_index'
    },
    token_prices_model='int_x402_token_prices_arbitrum',
    token_metadata_config={
        'type': 'source',
        'name': ['ARBITRUM_FLIPSIDE', 'dim_contracts']
    }
) }}
