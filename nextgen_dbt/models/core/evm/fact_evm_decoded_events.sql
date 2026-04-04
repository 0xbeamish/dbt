-- depends_on: {{ ref('fact_evm_events') }}

{# Configuration variables #}
{# Full refresh protection: when --full-refresh is passed but allow var is false,
   get_lookback_days() would return none (scan all data). Override to default lookback
   so the model runs as a normal incremental even if someone accidentally passes the flag. #}
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_evm_decoded_events", false) %}
{% set lookback_days = 3 if (_protected and _raw_lookback is none) else _raw_lookback %}
{% set decode_udf_version = var('decode_udf_version', 'v5.0') %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}
{% set fully_backfill_events = var('fully_backfill_events', []) %}

{# Chain control: only_run_chains restricts processing to specific chains.
   When empty (default), all chains in fact_evm_events are processed. #}
{% set only_run_chains = var('only_run_chains', []) %}

{# Execute-time detection: new/changed events since last sync #}
{# Runs BEFORE config block so detected topics flow to both pred filter and CTE filter #}
{% set detected_event_topics = [] %}
{% if is_incremental() and needs_model_build() %}
    {%- set recency_relation = adapter.get_relation(
        database='CORE', schema='REGISTRY', identifier='metadata_recency'
    ) -%}

    {%- if recency_relation is not none -%}
        {{ set_detection_warehouse('NEXTGEN_EVM_XL') }}

        {#- Check for missing recency rows (chains without rows get epoch watermark → detect all events) -#}
        {%- if only_run_chains | length > 0 -%}
            {%- set missing_check_query -%}
                SELECT COUNT(*) FROM CORE.REGISTRY.metadata_recency
                WHERE dimension_name = 'events_metadata'
                  AND consumer_model = 'decoded_events'
                  AND chain IN ({{ "'" ~ (only_run_chains | join("', '")) ~ "'" }})
            {%- endset -%}
            {%- set found_count = run_query(missing_check_query).columns[0].values()[0] -%}
            {%- if found_count | int < only_run_chains | length -%}
                {{ log("", info=true) }}
                {{ log("  ⚠ WARNING: " ~ (only_run_chains | length - found_count | int) ~ " chain(s) missing from metadata_recency. Run: dbt run -s int_metadata_recency", info=true) }}
                {{ log("", info=true) }}
            {%- endif -%}
        {%- endif -%}

        {#- Query MIN(synced_through_ts) across processing chains, excluding epoch chains.
            Epoch chains (1970-01-01) are brand new — new-chain detection handles them.
            Including them would drag MIN to epoch, detecting ALL events and hitting
            Snowflake's 200K IN clause limit. -#}
        {%- set recency_query -%}
            SELECT COALESCE(MIN(synced_through_ts), '1970-01-01'::TIMESTAMP_NTZ)
            FROM CORE.REGISTRY.metadata_recency
            WHERE dimension_name = 'events_metadata'
              AND consumer_model = 'decoded_events'
              AND synced_through_ts > '1970-01-01'::TIMESTAMP_NTZ
              {%- if only_run_chains | length > 0 %}
              AND chain IN ({{ "'" ~ (only_run_chains | join("', '")) ~ "'" }})
              {%- endif %}
        {%- endset -%}
        {%- set recency_result = run_query(recency_query) -%}
        {%- set synced_through = recency_result.columns[0].values()[0] if recency_result | length > 0 else '1970-01-01' -%}
    {%- else -%}
        {%- set synced_through = '1970-01-01' -%}
    {%- endif -%}

    {#- Detect events with effective_start_ts > synced_through (new events AND dim changes) -#}
    {#- Skip detection when synced_through is epoch (all chains are new → no meaningful baseline) -#}
    {%- set detection_skipped_reason = none -%}
    {%- if synced_through != '1970-01-01' and synced_through | string != '1970-01-01 00:00:00' -%}
        {#- Ratio-based rebuild detection: compare detected count against total dim size.
            - > 50% of dim changed → rebuild, not organic growth → skip detection
            - ≤ 50% but > 10K → safety cap (IN clause too large) → skip detection
            - ≤ 10K → normal detection, fetch topic_0s -#}
        {%- set detection_check_query -%}
            SELECT
                COUNT(*) as detected_count,
                (SELECT COUNT(*) FROM {{ ref('gold_events_metadata') }} WHERE is_current = TRUE) as total_dim_count,
                COUNT(DISTINCT effective_start_ts) as distinct_ts
            FROM {{ ref('gold_events_metadata') }}
            WHERE is_current = TRUE
              AND effective_start_ts > '{{ synced_through }}'
        {%- endset -%}
        {%- set check_result = run_query(detection_check_query) -%}
        {%- set detected_count = check_result.columns[0].values()[0] | int -%}
        {%- set total_dim_count = check_result.columns[1].values()[0] | int -%}
        {%- set distinct_ts_count = check_result.columns[2].values()[0] | int -%}

        {%- if detected_count == 0 -%}
            {#- Nothing to detect -#}
        {%- elif total_dim_count > 0 and detected_count > total_dim_count * 0.5 -%}
            {#- More than half the dim changed — this is a rebuild, not organic growth.
                Skip detection. The lookback window handles recent dates, and the
                post-hook will advance watermarks past the rebuild timestamp. -#}
            {%- set detection_skipped_reason = 'dim_rebuild' -%}
        {%- elif detected_count > 10000 -%}
            {#- Safety cap: too many events for an IN clause even if it's organic growth.
                This prevents Snowflake compilation issues. -#}
            {%- set detection_skipped_reason = 'too_many' -%}
        {%- else -%}
            {#- Normal detection: fetch the actual topic_0s -#}
            {%- set new_events_query -%}
                SELECT topic_zero
                FROM {{ ref('gold_events_metadata') }}
                WHERE is_current = TRUE
                  AND effective_start_ts > '{{ synced_through }}'
            {%- endset -%}
            {%- set new_events_result = run_query(new_events_query) -%}
            {%- if new_events_result | length > 0 -%}
                {%- set detected_event_topics = new_events_result.columns[0].values() | list -%}
            {%- endif -%}
        {%- endif -%}
    {%- endif -%}

    {{ log("", info=true) }}
    {{ log("============================================================", info=true) }}
    {{ log("DECODED EVENTS: Model-Level Detection", info=true) }}
    {{ log("============================================================", info=true) }}
    {%- if only_run_chains | length > 0 %}
    {{ log("  ONLY RUN CHAINS: " ~ only_run_chains | join(", "), info=true) }}
    {%- endif %}
    {%- if detection_skipped_reason == 'dim_rebuild' %}
    {{ log("  ⚠ DETECTION SKIPPED: " ~ detected_count ~ "/" ~ total_dim_count ~ " dim rows (" ~ (detected_count * 100 / total_dim_count) | round(0) ~ "%) changed — dim rebuild detected.", info=true) }}
    {{ log("    Timestamps: " ~ distinct_ts_count ~ " distinct. Proceeding with lookback-only. Post-hook will advance watermarks.", info=true) }}
    {%- elif detection_skipped_reason == 'too_many' %}
    {{ log("  ⚠ DETECTION SKIPPED: " ~ detected_count ~ "/" ~ total_dim_count ~ " events detected (safety cap: 10,000). Falling back to lookback-only.", info=true) }}
    {{ log("    For historical backfill, use fully_backfill_events.", info=true) }}
    {%- elif detected_event_topics | length > 0 %}
    {{ log("  DETECTED EVENTS: " ~ detected_event_topics | length ~ " topic_0s since " ~ synced_through, info=true) }}
    {%- else %}
    {{ log("  Detected events: None (synced through: " ~ synced_through ~ ")", info=true) }}
    {%- endif %}
    {%- if fully_backfill_chains | length > 0 %}
    {{ log("  BACKFILL CHAINS: " ~ fully_backfill_chains | join(", "), info=true) }}
    {%- endif %}
    {%- if fully_backfill_events | length > 0 %}
    {{ log("  BACKFILL EVENTS: " ~ fully_backfill_events | length ~ " topic_0s", info=true) }}
    {%- endif %}
    {{ log("============================================================", info=true) }}
    {{ log("", info=true) }}
{% endif %}

{# Combine forced + detected events for both pred filter and CTE filter #}
{% set all_backfill_events = fully_backfill_events + (detected_event_topics | list) %}

{{ config(
    alias="decoded_events",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_event_date_pred_filter(lookback_days, fully_backfill_chains, all_backfill_events, only_run_chains)
    ],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_XL', 'NEXTGEN_EVM_2XL')],
    post_hook=[
        "{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}",
        update_metadata_recency('events_metadata', 'decoded_events', 'GOLD.EVENTS_METADATA.events', only_run_chains)
    ],
    snowflake_warehouse='NEXTGEN_EVM_XL',
    enabled=true,
    full_refresh=var("allow_full_refresh_evm_decoded_events", false),
    tags=["evm_core", "protect_from_full_refresh"],
    database="GOLD",
    schema="EVM",
    group="evm_core"
) }}

-- Decoded EVM event logs
--
-- Incremental strategy: delete+insert with partition-level keys (artemis_chain_id, block_date)
-- Hybrid pass-through: emits ALL rows for affected partitions, but only invokes UDF on rows
-- that need decoding. Unchanged rows carry forward existing decoded_log via LEFT JOIN to {{ this }}.
--
-- CTE pipeline (4 CTEs):
--   1. existing_decoded: Cache decoded results from target for pass-through
--   2. events_with_dim: Source events + dim join + classification + pre-enrichment hash
--   3. decode_decision: LEFT JOIN to existing, compute needs_decode flag
--   4. final_decoded: Conditional UDF (pass-through → override → UDF)
--
-- Override handling: Inline VARIANT check on additional_chain_metadata:decoded_event_data
-- Event detection: Model-level detection before config, passed to both pred and CTE filters
-- Post-hook: Updates chain-level metadata_recency + sets clustering key

with existing_decoded as (
    {%- if is_incremental() %}
        select
            transaction_hash,
            event_index,
            artemis_chain_id,
            pre_enrichment_hash as existing_pre_enrichment_hash,
            decoded_log as existing_decoded_log,
            decoded_log_status as existing_decoded_log_status
        from {{ this }}
        where
            {{ build_chain_event_date_cte_filter(
                lookback_days, fully_backfill_chains, all_backfill_events,
                detect_new_chains=false, detect_new_events=false,
                only_run_chains=only_run_chains
            ) }}
    {%- else %}
        select
            null::varchar as transaction_hash,
            null::number as event_index,
            null::varchar as artemis_chain_id,
            null::varchar as existing_pre_enrichment_hash,
            null::variant as existing_decoded_log,
            null::boolean as existing_decoded_log_status
        where false
    {%- endif %}
),

events_with_dim as (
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
        e.additional_chain_metadata,
        e.artemis_chain_id,
        e.chain,
        e.vm_type,
        e.source_system,
        e.ingested_at,
        e.source_row_hash as upstream_source_row_hash,
        array_size(e.topics) - 1 as indexed_topic_count,
        ed.event_name,
        ed.event_info,
        -- Pre-enrichment hash: upstream + ABI identity + UDF version
        -- Classification (event_category, event_type) intentionally excluded —
        -- reclassifying an event should NOT trigger expensive UDF re-invocation
        md5(concat_ws('|',
            e.source_row_hash,
            coalesce(ed.event_name::varchar, ''),
            coalesce(ed.event_info::varchar, ''),
            '{{ decode_udf_version }}'
        )) as pre_enrichment_hash
    from {{ ref("fact_evm_events") }} e
    inner join {{ ref("gold_events_metadata") }} ed
        on e.topic_0 = ed.topic_zero
        and (array_size(e.topics) - 1) = ed.indexed_topic_count
        and ed.is_current = true
    where {{ build_chain_event_date_cte_filter(
        lookback_days, fully_backfill_chains, all_backfill_events,
        detect_new_chains=true, detect_new_events=false,
        only_run_chains=only_run_chains
    ) }}
),

decode_decision as (
    select
        ewd.*,
        ed.existing_pre_enrichment_hash,
        ed.existing_decoded_log,
        ed.existing_decoded_log_status,
        {%- if is_incremental() %}
        (
            ed.existing_pre_enrichment_hash is null
            or ewd.pre_enrichment_hash != ed.existing_pre_enrichment_hash
        ) as needs_decode
        {%- else %}
        true as needs_decode
        {%- endif %}
    from events_with_dim ewd
    left join existing_decoded ed
        on ewd.transaction_hash = ed.transaction_hash
        and ewd.event_index = ed.event_index
        and ewd.artemis_chain_id = ed.artemis_chain_id
),

final_decoded as (
    -- Output: pure decode artifact. No dim classifications (event_category, event_type).
    -- Classifications available via vw_evm_decoded_events_current (analyst) or dim re-join (pipeline).
    -- Dropped: topics, topic_data, data, event_info, event_name, event_category, event_type,
    --          additional_chain_metadata (large or dim columns, available via upstream/dim join)
    select
        -- CHAIN IDENTITY
        chain,
        artemis_chain_id,
        vm_type,

        -- BLOCK CONTEXT
        block_date,
        block_timestamp,
        block_number,

        -- TRANSACTION + EVENT IDENTITY
        transaction_hash,
        transaction_index,
        event_index,
        contract_address,
        tx_from_address,
        tx_to_address,
        topic_0,
        indexed_topic_count,

        -- DECODE OUTPUT
        -- Three priorities: (1) pass-through (not needs_decode), (2) override, (3) UDF
        iff(
            not needs_decode or additional_chain_metadata:decoded_event_data is not null,
            null,
            pc_dbt_db.prod.decode_evm_event_log_v5(event_info, data, topics)
        ) as _udf_result,
        case
            when not needs_decode then existing_decoded_log
            when additional_chain_metadata:decoded_event_data is not null
                then additional_chain_metadata:decoded_event_data:decoded_log
            else _udf_result[0]
        end as decoded_log,
        case
            when not needs_decode then existing_decoded_log_status
            when additional_chain_metadata:decoded_event_data is not null then true
            else _udf_result[1]::boolean
        end as decoded_log_status,
        coalesce(data != '0x', false) as has_event_data,

        -- PIPELINE METADATA
        source_system,
        ingested_at,
        upstream_source_row_hash,
        pre_enrichment_hash,
        md5(concat_ws('|',
            pre_enrichment_hash,
            coalesce(decoded_log::varchar, ''),
            coalesce(decoded_log_status::varchar, '')
        )) as source_row_hash
    from decode_decision
)

select
    * exclude (_udf_result),
    current_timestamp() as processed_at,
    '{{ invocation_id }}' as dbt_invocation_id
from final_decoded
