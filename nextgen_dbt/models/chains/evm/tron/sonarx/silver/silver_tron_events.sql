{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_TRON_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TRON_MEDIUM', 'NEXTGEN_TRON_XL')],
    database="SILVER",
    schema="TRON"
) }}

{# Silver layer: ACTIVE for Tron events
   Tron has no base events table from SonarX — token transfers ARE the events.
   This model maps bronze_tron_token_transfers to the standard events schema and
   enriches with tx addresses from bronze_tron_transactions (same pattern as Tempo Silver events).

   For TRC20 transfers, we construct synthetic EVM-compatible topics:
   - topic_0: Transfer(address,address,uint256) event signature
   - topic_1: left-padded sender address (32 bytes)
   - topic_2: left-padded recipient address (32 bytes)
   This allows downstream consumers to use standard EVM event log patterns.

   For TRC10/TRC721/Internal transfers, topic_0 is NULL (no EVM equivalent).
   All decoded data lives in additional_chain_metadata.decoded_event_data.
#}

{% set transfer_topic = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef' %}

with bronze_token_transfers as (
    select * from {{ ref("bronze_tron_token_transfers") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

bronze_transactions as (
    select * from {{ ref("bronze_tron_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

events_mapped as (
    select
        tt.block_number,
        tt.block_timestamp,
        tt.block_date,
        tt.transaction_hash,
        tt.transaction_index,
        tt.event_index,
        tt.contract_address,
        {# Construct synthetic topics for TRC20 (standard EVM Transfer event format) #}
        {# For mint/burn transfers sender or recipient may be NULL — coalesce to zero-address
           so topics array gets a properly padded address instead of a NULL element #}
        case
            when tt.transfer_type = 'TRC20' then
                array_construct(
                    '{{ transfer_topic }}',
                    '0x' || lpad(replace(coalesce(tt.sender, '0x' || repeat('0', 40)), '0x', ''), 64, '0'),
                    '0x' || lpad(replace(coalesce(tt.recipient, '0x' || repeat('0', 40)), '0x', ''), 64, '0')
                )::variant
            else null::variant
        end as topics,
        case when tt.transfer_type = 'TRC20' then '{{ transfer_topic }}' else null end::varchar(16777216) as topic_0,
        case when tt.transfer_type = 'TRC20' then '0x' || lpad(replace(coalesce(tt.sender, '0x' || repeat('0', 40)), '0x', ''), 64, '0') else null end::varchar(16777216) as topic_1,
        case when tt.transfer_type = 'TRC20' then '0x' || lpad(replace(coalesce(tt.recipient, '0x' || repeat('0', 40)), '0x', ''), 64, '0') else null end::varchar(16777216) as topic_2,
        null::varchar(16777216) as topic_3,
        {# data: null — decoded values are in additional_chain_metadata #}
        null::varchar(16777216) as data,
        false::boolean as event_removed,
        {# Enriched from transactions #}
        t.origin_function_signature,
        t.tx_succeeded,
        {# topic_data: concatenation of topic_1 and topic_2 without 0x prefix #}
        case
            when tt.transfer_type = 'TRC20' then
                lpad(replace(coalesce(tt.sender, '0x' || repeat('0', 40)), '0x', ''), 64, '0') ||
                lpad(replace(coalesce(tt.recipient, '0x' || repeat('0', 40)), '0x', ''), 64, '0')
            else null
        end::varchar(16777216) as topic_data,
        t.from_address::varchar(16777216) as tx_from_address,
        t.to_address::varchar(16777216) as tx_to_address,
        {# Pre-decoded transfer data from bronze_tron_token_transfers #}
        tt.additional_chain_metadata,
        tt.artemis_chain_id,
        tt.chain,
        tt.vm_type,
        tt.source_system,
        tt.ingested_at,
        {# Recomputed Silver hash including tx addresses #}
        md5(concat_ws('|',
            tt.source_row_hash,
            coalesce(lower(t.from_address), ''),
            coalesce(lower(t.to_address), ''),
            coalesce(t.origin_function_signature, ''),
            coalesce(t.tx_succeeded::varchar, '')
        )) as source_row_hash,
        current_timestamp::timestamp_ntz as updated_at
    from bronze_token_transfers tt
    left join bronze_transactions t
        on tt.transaction_hash = t.transaction_hash
        and tt.block_number = t.block_number
)

select * from events_mapped
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
