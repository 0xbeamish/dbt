{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["block_number", "transaction_index", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["block_number", "transaction_index", "event_index", "ingested_at"],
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
    select
        transaction_hash,
        event_index,
        additional_chain_metadata as transfer_metadata,
        source_row_hash as transfer_row_hash
    from {{ ref("bronze_provenance_transfers") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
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

        {# Extract common attribute values by key name using lateral flatten #}
        (select lower(f.value:value::varchar)
         from lateral flatten(input => e.attributes) f
         where f.value:key::varchar in ('sender', 'spender')
         limit 1
        )::varchar as event_sender,

        (select lower(f.value:value::varchar)
         from lateral flatten(input => e.attributes) f
         where f.value:key::varchar in ('recipient', 'receiver')
         limit 1
        )::varchar as event_recipient,

        (select f.value:value::varchar
         from lateral flatten(input => e.attributes) f
         where f.value:key::varchar = 'amount'
         limit 1
        )::varchar as event_amount_raw,

        (select f.value:value::varchar
         from lateral flatten(input => e.attributes) f
         where f.value:key::varchar = 'action'
         limit 1
        )::varchar as event_action,

        (select lower(f.value:value::varchar)
         from lateral flatten(input => e.attributes) f
         where f.value:key::varchar in ('validator', 'validator_address')
         limit 1
        )::varchar as event_validator,

        coalesce(e.tx_succeeded, t.tx_succeeded) as tx_succeeded,

        {# Fold transfer data into additional_chain_metadata via COALESCE
           Transfer metadata (decoded_event_data) takes precedence when present #}
        coalesce(
            tr.transfer_metadata,
            object_construct(
                'block_hash', e.additional_chain_metadata:block_hash,
                'tx_gas_used', t.gas_used,
                'tx_gas_wanted', t.gas_wanted,
                'tx_fee', t.fee,
                'tx_fee_raw', t.fee_raw
            )
        )::variant as additional_chain_metadata,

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
            coalesce(t.fee, '') || '|' ||
            coalesce(tr.transfer_row_hash, '')
        )::varchar as source_row_hash

    from bronze_events e
    left join bronze_transactions t
        on e.transaction_hash = t.transaction_hash
        and e.block_number = t.block_number
    left join bronze_transfers tr
        on e.transaction_hash = tr.transaction_hash
        and e.event_index = tr.event_index
)

select * from events_enriched
where {{ build_hash_based_filter(
    ['block_number', 'transaction_index', 'event_index'],
    'source_row_hash', this, 'block_date', lookback_days
) }}
