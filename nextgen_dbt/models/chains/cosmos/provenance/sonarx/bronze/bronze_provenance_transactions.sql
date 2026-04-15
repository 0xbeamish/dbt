{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    snowflake_warehouse='NEXTGEN_PROVENANCE_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PROVENANCE_MEDIUM', 'NEXTGEN_PROVENANCE_XL')],
    database="BRONZE",
    schema="PROVENANCE"
) }}

{# Bronze layer: Normalize SonarX Provenance transactions to Cosmos gold schema
   - FEE is human-readable HASH amount, SOURCE_FEE is atomic nhash (9 decimals)
   - No from/to address — Cosmos txs are message containers
   - Pack protobuf data, proof fields, and metadata into additional_chain_metadata
#}

with raw_txs as (
    select * from {{ ref("raw_provenance_transactions") }}
    where {{ build_date_cte_filter(date_column='datetime', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'provenance'
        and is_current = true
)

select
    rt.block_height::number(38,0) as block_number,
    rt.datetime::timestamp_ntz as block_timestamp,
    rt.datetime::date as block_date,
    rt.transaction_hash::varchar as transaction_hash,
    rt.transaction_index::number(38,0) as transaction_index,
    rt.gas_used::number(38,0) as gas_used,
    rt.gas_wanted::number(38,0) as gas_wanted,
    rt.fee::float as fee,
    rt.source_fee::varchar as fee_raw,
    rt.usd_fee::float as usd_fee,
    rt.fee_token_address::varchar as fee_token_address,
    rt.fee_token_symbol::varchar as fee_token_symbol,
    rt.success::boolean as tx_succeeded,
    rt.error_message::varchar as error_message,
    rt.code::number(38,0) as code,
    object_construct(
        'encoded_transaction', rt.encoded_transaction,
        'data', rt.data,
        'info', rt.info,
        'codespace', rt.codespace,
        'fee_token_name', rt.fee_token_name,
        'block_hash', rt.block_hash,
        'is_from_block_results', rt.is_from_block_results,
        'proof', object_construct(
            'data', rt.proof_data,
            'root_hash', rt.proof_root_hash,
            'total_transactions', rt.proof_total_transactions,
            'index', rt.proof_index,
            'leaf_hash', rt.proof_leaf_hash,
            'aunts', rt.proof_aunts
        )
    )::variant as additional_chain_metadata,
    ca.artemis_chain_id::varchar as artemis_chain_id,
    ca.chain::varchar as chain,
    ca.vm_type::varchar as vm_type,
    'sonarx'::varchar as source_system,
    rt.ingested_at::timestamp_ntz as ingested_at,
    md5(
        coalesce(rt.transaction_hash, '') || '|' ||
        coalesce(rt.gas_used::varchar, '') || '|' ||
        {{ normalize_numeric_for_hash('rt.fee', precision=9) }} || '|' ||
        coalesce(rt.success::varchar, '') || '|' ||
        coalesce(rt.code::varchar, '')
    )::varchar as source_row_hash
from raw_txs rt
cross join chain_assignment ca
