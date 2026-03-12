{# Set configuration variables #}
{% set lookback_days = get_lookback_days() %}
{% set decode_udf_version = var('decode_udf_version', 'v5.0') %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}
{% set fully_backfill_events = var('fully_backfill_events', []) %}

{{ config(
    alias="decoded_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_chain_event_date_pred_filter(lookback_days, fully_backfill_chains, fully_backfill_events)
    ],
    cluster_by=["artemis_chain_id", "block_date"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_MEDIUM', 'NEXTGEN_EVM_2XL')],
    post_hook=[update_metadata_recency('events_metadata', 'decoded_events', 'GOLD.EVENTS_METADATA.events')],
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
    database="CORE",
    schema="EVM",
    group="core"
) }}

-- Decoded EVM event logs
--
-- Incremental strategy (compile-time detection):
--   1. downstream_hashes: Cache existing hashes from target for comparison
--   2. events: Load from upstream with compile-time filter:
--      - Normal incremental: lookback window
--      - New chains: detected via target inspection (full historical load)
--      - New events: detected via dim watermark (full historical load)
--      - Forced: explicit override via vars
--   3. events_with_dim_hash: Join gold_events_metadata, compute pre-enrichment hash
--   4. pre_filtered_events: Filter before UDF (hash changed or new)
--   5. decoded_events: Call UDF on filtered rows
--   6. filtered_decoded_events: Filter after UDF (hash changed or new)
--
-- Post-hook: Updates int_metadata_recency for events_metadata dimension

with downstream_hashes as (
    -- Cache hashes from target table ONCE (avoids scanning {{ this }} twice for two-stage filtering)
    {% if is_incremental() %}
        select
            transaction_hash,
            event_index,
            artemis_chain_id,
            topic_0,
            indexed_topic_count,
            pre_enrichment_hash as existing_pre_enrichment_hash,  -- For pre-UDF filter (stage 4)
            source_row_hash as existing_final_hash                -- For post-UDF filter (stage 6)
        from {{ this }}
        where
            {{ build_chain_event_date_cte_filter(lookback_days, fully_backfill_chains, fully_backfill_events) }}
    {% else %}
        -- Full refresh: empty CTE with matching schema so LEFT JOINs return NULL (all rows pass)
        select
            null::varchar as transaction_hash,
            null::number as event_index,
            null::varchar as artemis_chain_id,
            null::varchar as topic_0,
            null::number as indexed_topic_count,
            null::varchar as existing_pre_enrichment_hash,
            null::varchar as existing_final_hash
        where false
    {% endif %}
),

events as (
    -- Load events with compile-time filter
    -- No LEFT JOINs needed: new chain/event detection happens at compile time
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,
        e.transaction_hash,
        e.transaction_index,
        e.event_index,
        e.contract_address,
        e.topic_0,
        e.topics,
        e.topic_data,
        e.data,
        e.tx_to_address,
        e.tx_from_address,
        e.artemis_chain_id,
        e.chain,
        e.vm_type,
        e.source_system,
        e.ingested_at,
        e.source_row_hash,
        e.has_override,
        e.override_event_type,
        e.override_decoded_log,
        array_size(e.topics) - 1 as indexed_topic_count
    from {{ ref("fact_evm_events") }} e
    where {{ build_chain_event_date_cte_filter(lookback_days, fully_backfill_chains, fully_backfill_events, detect_new_chains=true, detect_new_events=true) }}
),

events_with_dim_hash as (
    -- Join gold_events_metadata and compute pre-enrichment hash (before UDF call)
    select
        e.*,
        ed.event_name,
        ed.event_info,
        ed.is_token_transfer,
        ed.is_approval,
        ed.is_swap,
        -- Pre-enrichment hash: upstream + dimension + UDF version (excludes UDF output)
        md5(concat_ws('|',
            e.source_row_hash,
            coalesce(ed.event_name::varchar, ''),
            coalesce(ed.event_info::varchar, ''),
            '{{ decode_udf_version }}'
        )) as pre_enrichment_hash
    from events e
    -- INNER JOIN: Only decode events with known signatures in events_metadata
    inner join {{ ref("gold_events_metadata") }} ed
        on e.topic_0 = ed.topic_zero
        and e.indexed_topic_count = ed.indexed_topic_count
        and ed.is_current = true
),

pre_filtered_events as (
    -- Filter BEFORE UDF: only rows with new/changed pre-enrichment hash
    select ewdh.*
    from events_with_dim_hash ewdh
    left join downstream_hashes dh
        on ewdh.transaction_hash = dh.transaction_hash
        and ewdh.event_index = dh.event_index
        and ewdh.artemis_chain_id = dh.artemis_chain_id
    where
        {% if not is_incremental() %}
            1=1
        {% else %}
            dh.existing_pre_enrichment_hash is null
            or ewdh.pre_enrichment_hash != dh.existing_pre_enrichment_hash
        {% endif %}
),

decoded_events as (
    -- Call UDF on pre-filtered rows only
    -- Override handling: If has_override=true, use override_decoded_log instead of calling UDF
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,
        e.transaction_hash,
        e.transaction_index,
        e.event_index,
        e.contract_address,
        e.topic_0,
        e.topics,
        e.topic_data,
        e.data,
        e.tx_to_address,
        e.tx_from_address,
        e.artemis_chain_id,
        e.chain,
        e.vm_type,
        e.source_system,
        e.ingested_at,
        e.source_row_hash as upstream_source_row_hash,
        e.indexed_topic_count,
        e.event_name,
        e.event_info,
        e.pre_enrichment_hash,
        e.has_override,
        e.override_event_type,
        e.override_decoded_log,
        -- Decode event log: Use override if has_override is true, otherwise call UDF
        -- IFF ensures UDF is NOT called when override exists (unlike COALESCE which evaluates all args)
        iff(
            e.has_override = true,
            null,
            pc_dbt_db.prod.decode_evm_event_log_v5(e.event_info, e.data, e.topics)
        ) as _udf_result,
        -- Extract decoded_log: prefer override, fallback to UDF result
        iff(
            e.has_override = true,
            e.override_decoded_log,
            _udf_result[0]
        ) as decoded_log,
        -- Decode status: true if has_override is true, otherwise from UDF
        iff(
            e.has_override = true,
            true,
            _udf_result[1]::boolean
        ) as decoded_log_status,
        -- Final hash: pre_enrichment_hash + decoded output
        md5(concat_ws('|',
            e.pre_enrichment_hash,
            coalesce(iff(e.has_override = true, e.override_decoded_log, _udf_result[0])::varchar, ''),
            coalesce(iff(e.has_override = true, 'true', _udf_result[1]::varchar), '')
        )) as source_row_hash
    from pre_filtered_events e
),

filtered_decoded_events as (
    -- Filter AFTER UDF: only rows with new/changed final hash
    select de.*
    from decoded_events de
    left join downstream_hashes dh
        on de.transaction_hash = dh.transaction_hash
        and de.event_index = dh.event_index
        and de.artemis_chain_id = dh.artemis_chain_id
    where
        {% if not is_incremental() %}
            1=1
        {% else %}
            dh.existing_final_hash is null
            or de.source_row_hash != dh.existing_final_hash
        {% endif %}
)

select
    * exclude (_udf_result),
    current_timestamp() as processed_at,
    '{{ invocation_id }}' as dbt_invocation_id
from filtered_decoded_events
