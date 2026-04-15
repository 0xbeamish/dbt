{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    snowflake_warehouse='NEXTGEN_PROVENANCE_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PROVENANCE_MEDIUM', 'NEXTGEN_PROVENANCE_2XL')],
    database="SILVER",
    schema="PROVENANCE"
) }}

{# Silver layer: ACTIVE for Provenance events
   Two enrichment passes:

   1. Transaction context — LEFT JOIN to bronze_provenance_transactions for
      gas, fee, and tx_succeeded (same pattern as Goldsky EVM Silver events
      enriching with tx_from/tx_to addresses).

   2. Transfer data — LEFT JOIN to bronze_provenance_transfers for pre-decoded
      transfer metadata (from/to/amount/token/usd_value). Folded into
      additional_chain_metadata.decoded_event_data via COALESCE, with transfer
      data taking precedence (same pattern as Tempo TIP-20 transfers).

   3. Attribute extraction — extracts sender, recipient, amount, action, and
      validator from the attributes JSON for common Cosmos event types.
#}

with bronze_events as (
    select * from {{ ref("bronze_provenance_events") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
),

bronze_transactions as (
    select
        transaction_hash,
        block_number,
        gas_used,
        gas_wanted,
        fee,
        fee_raw,
        tx_succeeded
    from {{ ref("bronze_provenance_transactions") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
),

bronze_transfers as (
    select * from {{ ref("bronze_provenance_transfers") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
),

{# Single flatten pass for attribute extraction — avoids 5 correlated subqueries on 699M rows.
   Known limitation: MAX() picks lexicographically largest value when multiple matching keys exist
   (e.g., multi-token amount events). Acceptable trade-off for performance on 699M rows. #}
attr_extract as (
    select
        block_number, transaction_index, event_index,
        lower(max(case when f.value:key::varchar in ('sender', 'spender')
            then f.value:value::varchar end))::varchar as event_sender,
        lower(max(case when f.value:key::varchar in ('recipient', 'receiver')
            then f.value:value::varchar end))::varchar as event_recipient,
        max(case when f.value:key::varchar = 'amount'
            then f.value:value::varchar end)::varchar as event_amount_raw,
        max(case when f.value:key::varchar = 'action'
            then f.value:value::varchar end)::varchar as event_action,
        lower(max(case when f.value:key::varchar in ('validator', 'validator_address')
            then f.value:value::varchar end))::varchar as event_validator
    from bronze_events,
    lateral flatten(input => attributes) f
    group by 1, 2, 3
),

events_enriched as (
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,
        e.transaction_hash,
        e.transaction_index,
        e.event_index,
        e.event_type,
        e.attributes,

        a.event_sender,
        a.event_recipient,
        a.event_amount_raw,
        a.event_action,
        a.event_validator,

        coalesce(t.tx_succeeded, e.tx_succeeded) as tx_succeeded,

        {# Transfer data arrives pre-packed from Bronze transfers as additional_chain_metadata.
           When transfer match exists, merge both: transfer decoded_event_data + event block_hash.
           Without this, COALESCE would drop block_hash entirely for transfer events. #}
        case
            when tr.additional_chain_metadata is not null
            then object_insert(tr.additional_chain_metadata, 'block_hash', e.additional_chain_metadata:block_hash)
            else e.additional_chain_metadata
        end::variant as additional_chain_metadata,

        e.artemis_chain_id,
        e.chain,
        e.vm_type,
        e.source_system,
        e.ingested_at,

        {# Recomputed Silver hash including tx + transfer enrichment #}
        md5(
            coalesce(e.source_row_hash, '') || '|' ||
            coalesce(t.tx_succeeded::varchar, '') || '|' ||
            coalesce(t.gas_used::varchar, '') || '|' ||
            {{ normalize_numeric_for_hash('t.fee', precision=9) }} || '|' ||
            coalesce(tr.source_row_hash, '')
        )::varchar as source_row_hash

    from bronze_events e
    left join attr_extract a
        on e.block_number = a.block_number
        and e.transaction_index = a.transaction_index
        and e.event_index = a.event_index
    left join bronze_transactions t
        on e.transaction_hash = t.transaction_hash
        and e.block_number = t.block_number
    left join bronze_transfers tr
        on e.transaction_hash = tr.transaction_hash
        and e.block_number = tr.block_number
        and e.event_index = tr.event_index
)

select * from events_enriched
