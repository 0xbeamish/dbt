{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_token_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_TRON_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TRON_MEDIUM', 'NEXTGEN_TRON_XL')],
    database="BRONZE",
    schema="TRON"
) }}

{# Bronze layer: Normalize SonarX TOKEN_TRANSFERS (analogous to Tempo's bronze_tip20_transfers)
   - SonarX provides pre-decoded token transfer data with both EVM and TRX addresses
   - Use EVM (0x) format addresses for nextgen compatibility
   - Build decoded_event_data in additional_chain_metadata (matches Tempo TIP-20 pattern)
   - Includes TRC20, TRC10, TRC721, and Internal transfer types
   - Silver will map these to the standard events schema
#}

with raw_token_transfers as (
    select * from {{ ref("raw_tron_token_transfers") }}
    where {{ build_date_cte_filter(date_column='datetime', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'tron'
        and is_current = true
)

select
    rt.block_number::number(38,0) as block_number,
    rt.datetime::timestamp_ntz as block_timestamp,
    rt.datetime::date as block_date,
    lower(rt.transaction_hash)::varchar(16777216) as transaction_hash,
    rt.transaction_index::number(38,0) as transaction_index,
    {# event_index: SonarX assigns log_index = -999 (sentinel) to ALL Internal transfers within a tx.
       This means (transaction_hash, log_index) is NOT unique — multiple Internal transfers per tx collide.
       internal_transaction_index differentiates them, but its values (0, 1, 2, ...) overlap with
       log_index values of TRC20/TRC721 events in the same tx, so direct substitution also collides.
       Solution: offset Internal indices into negative space (-1000 - idx) to separate the two namespaces.
       The raw internal_transaction_index is preserved in additional_chain_metadata.tron_transfer_metadata. #}
    case
        when rt.type = 'Internal'
        then (-1000 - coalesce(rt.internal_transaction_index, 0))
        else rt.log_index
    end::number(38,0) as event_index,
    {# EVM contract address: For TRC20/TRC721, evm_token_address is a valid 0x hex address.
       For TRC10/Internal, evm_token_address is a NUMERIC TokenId (e.g., '1005074'), NOT a hex address.
       SonarX sets evm_token_address = token_address for non-EVM token types.
       We filter these out by only accepting 0x-prefixed values, then fall back to evm_contract_address
       (which is a valid hex address for Internal transfers, NULL for TRC10).
       Result: TRC20/TRC721 → hex token address, Internal → hex contract address, TRC10 → NULL.
       The native TokenId is always preserved in additional_chain_metadata.decoded_log.trx_token_address. #}
    lower(coalesce(
        case when rt.evm_token_address like '0x%' then rt.evm_token_address end,
        rt.evm_contract_address
    ))::varchar(16777216) as contract_address,
    {# Sender and recipient in EVM format #}
    lower(rt.from_address)::varchar(16777216) as sender,
    lower(rt.to_address)::varchar(16777216) as recipient,
    {# Transfer metadata #}
    rt.type::varchar(16777216) as transfer_type,
    rt.symbol::varchar(16777216) as token_symbol,
    rt.name::varchar(16777216) as token_name,
    rt.transaction_info_result::varchar(16777216) as transaction_info_result,
    {# Pre-decoded transfer data packed into additional_chain_metadata
       Matches Tempo TIP-20 pattern for downstream consumption.
       decoded_log keys: from, to, value — matches decode_evm_event_log_v5 output for Transfer signature.
       IMPORTANT: 'value' must be ATOMIC UNITS (source_value = raw token units), NOT human-readable.
       This matches Tempo (goldsky_hex_to_number → atomic) and Optimism genesis (balance_raw → atomic).
       SonarX 'value' (rt.value) is pre-divided by decimals (human-readable) — kept as 'value_human' for free.
       Extra keys (value_human, symbol, token_name, token_address) are additive and don't break downstream consumers.
       tron_transfer_metadata: preserves source columns not mapped to standard Bronze schema. #}
    object_construct_keep_null(
        'decoded_event_data', object_construct_keep_null(
            'event_type', lower(rt.type) || '_transfer',
            'decoded_log', object_construct(
                'from', lower(rt.from_address),
                'to', lower(rt.to_address),
                'value', rt.source_value,
                'value_human', rt.value,
                'symbol', rt.symbol,
                'token_name', rt.name,
                {# Same hex-only filter as top-level contract_address (see comment above).
                   trx_token_address preserves the raw SonarX token_address for all types,
                   including numeric TRC10 TokenIds (e.g., '1005074') and T-prefix TRC20 addresses. #}
                'token_address', lower(coalesce(
                    case when rt.evm_token_address like '0x%' then rt.evm_token_address end,
                    rt.evm_contract_address
                )),
                'trx_token_address', rt.token_address
            )
        ),
        'tron_transfer_metadata', object_construct_keep_null(
            'block_hash', rt.block_hash,
            'internal_transaction_index', rt.internal_transaction_index,
            'transaction_info_result', rt.transaction_info_result,
            'trx_from_address', rt.trx_from_address,
            'trx_to_address', rt.trx_to_address,
            'trx_contract_address', rt.trx_contract_address
        )
    ) as additional_chain_metadata,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'sonarx' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    md5(concat_ws('|',
        coalesce(lower(coalesce(
            case when rt.evm_token_address like '0x%' then rt.evm_token_address end,
            rt.evm_contract_address
        )), ''),
        coalesce(lower(rt.from_address), ''),
        coalesce(lower(rt.to_address), ''),
        coalesce(rt.value::varchar, ''),
        coalesce(rt.type, '')
    )) as source_row_hash
from raw_token_transfers rt
cross join chain_assignment c
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
