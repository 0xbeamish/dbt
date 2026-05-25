-- depends_on: {{ ref('fact_evm_events') }}

{# ============================================================================
   EXECUTION ORDER (mirrors fact_evm_token_transfers.sql — see models/core/evm/CLAUDE.md)

   dbt renders this file twice. On the FIRST pass (parse, execute=False), it
   extracts config and builds the manifest — execute blocks are skipped, all
   runtime variables default to []. On the SECOND pass (run, execute=True),
   execute blocks fire run_query() calls against Snowflake, populating
   detection variables that flow into the config block.

   Phase 1 — JINJA RENDERING (execute=True)
     1a. Variable initialization + full refresh protection
     1b. Detection: USE WAREHOUSE, watermark lookup, ratio-based rebuild check,
         (topic_zero, itc) pair fetch (all via run_query)
         de_output_hash suppression: skips classification-only changes where
         event_name + event_info are identical (event_category/event_type are
         view-resolved, don't affect base table output).
         NOTE: No orphan detection (unlike token_transfers) — decoded_events
         doesn't filter by event_category, so reclassifications don't create orphans.
     1c. Detection logging
     1d. Config block renders — detected topics flow to pred filter + CTE filter

   Phase 2 — PRE-HOOK
     2a. dynamic_warehouse_prehook: USE WAREHOUSE for model execution

   Phase 3 — MODEL EXECUTION (inside BEGIN/COMMIT transaction)
     3a. CREATE TEMP TABLE (CTAS staging — the SELECT query below)
         CTE pipeline: existing_decoded → events_with_dim → decode_decision → final_decoded
     3b. DELETE from target WHERE unique_key IN (staging) AND pred_filter
     3c. INSERT INTO target FROM staging
     3d. COMMIT

   Phase 4 — POST-HOOKS (sequential, outside transaction)
     4a. set_clustering_key: ALTER TABLE CLUSTER BY
     4b. update_metadata_recency: advances synced_through_ts watermark
   ============================================================================ #}

{# --- Phase 1a: Variable initialization --- #}
{# Full refresh protection: when --full-refresh is passed but allow var is false,
   get_lookback_days() would return none (scan all data). Override to default lookback
   so the model runs as a normal incremental even if someone accidentally passes the flag. #}
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_evm_decoded_events", false) %}
{% set lookback_days = 3 if (_protected and _raw_lookback is none) else _raw_lookback %}
{% set decode_udf_version = var('decode_udf_version', 'v5.0') %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set fully_backfill_events = var('fully_backfill_events', []) %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{# --- Phase 1b: Detection (execute-time only) --- #}
{# Two detection systems, both gated by dbt vars:

   1. CHAIN DETECTION (enable_chain_detection, default: true)
      Finds chains in upstream that aren't yet in this table, appends them to
      fully_backfill_chains.

      PARSE vs EXECUTE TIMING — this is critical for understanding filter behavior:

        Source of fully_backfill_chains    | Resolved at | CTE filter? | Pred filter?
        ----------------------------------|-------------|-------------|-------------
        --vars '{"fully_backfill_chains":  | PARSE time  | YES         | YES
          ["ethereum"]}'  (manual)        |             |             |
        Phase 1b detection (append)        | EXECUTE time| YES         | NO

      WHY: dbt renders the file twice. On the parse pass, config() extracts
      incremental_predicates (the pred filter). On the run pass, config() is a
      no-op — the pred filter is already locked. Phase 1b detection runs during
      the run pass, so its appended chains are invisible to the pred filter.

      Manual --vars resolve at parse time, so they DO reach the pred filter.
      This is how fully_backfill_chains enables full delete+replace of an existing
      chain — the pred filter generates OR chain IN ('ethereum'), matching all rows.

      WHY DETECTED CHAINS ARE SAFE WITHOUT PRED FILTER: New chains have zero
      existing rows in the target table. dbt's DELETE is scoped by
      WHERE (unique_key) IN (staging) — no matching rows means no deletes.
      The INSERT adds all new rows unconditionally.

      DO NOT use the Phase 1b append pattern for anything that needs to delete
      existing rows. If a future use case requires deleting+replacing data for
      detected chains, it would need a bridge table like events.

   2. EVENT DETECTION (enable_event_detection, default: false)
      Watermark-based dim-change detection that finds new/changed ABI signatures
      and backfills historical data. Uses the bridge temp table pattern to reach
      both CTE filter (source SELECT) and pred filter (target DELETE). The bridge
      subquery is a static SQL string evaluated by Snowflake at DELETE time,
      bypassing the parse-time lockout.  #}
{% set detected_event_topics = [] %}
{% set detected_new_chains = [] %}
{% set enable_event_detection = var('enable_event_detection', false) %}
{% set enable_chain_detection = var('enable_chain_detection', true) %}
{% if is_incremental() and needs_model_build() %}

  {# Set detection warehouse once for all detection queries #}
  {% if enable_chain_detection or enable_event_detection %}
    {{ set_detection_warehouse('NEXTGEN_EVM_XL') }}
  {% endif %}

  {# --- Chain detection: auto-detect new chains in upstream --- #}
  {% if enable_chain_detection %}
    {%- set existing_chains_query -%}
        SELECT DISTINCT chain FROM {{ this }}
    {%- endset -%}
    {%- set existing_chains = run_query(existing_chains_query).columns[0].values() -%}

    {%- set source_chains_query -%}
        SELECT DISTINCT chain FROM {{ ref('fact_evm_events') }}
        WHERE block_date >= DATEADD(day, -{{ lookback_days }}, SYSDATE()::date)
        {%- if only_run_chains | length > 0 %}
        AND chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
        {%- endif %}
    {%- endset -%}
    {%- set source_chains = run_query(source_chains_query).columns[0].values() -%}

    {%- for chain_name in source_chains -%}
        {%- if chain_name not in existing_chains -%}
            {%- do detected_new_chains.append(chain_name) -%}
            {%- do fully_backfill_chains.append(chain_name) -%}
        {%- endif -%}
    {%- endfor -%}
  {% endif %}

  {# --- Event detection: watermark-based dim-change detection --- #}
  {% if enable_event_detection %}
    {%- set recency_relation = adapter.get_relation(
        database='CORE', schema='REGISTRY', identifier='metadata_recency'
    ) -%}

    {%- if recency_relation is not none -%}

        {#- Check for missing recency rows (chains without rows get epoch watermark → detect all events) -#}
        {%- if only_run_chains | length > 0 -%}
            {%- set missing_check_query -%}
                SELECT COUNT(*) FROM CORE.REGISTRY.metadata_recency
                WHERE dimension_name = 'events_metadata'
                  AND consumer_model = 'decoded_events'
                  AND {{ build_chain_in_clause(only_run_chains) }}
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
              AND {{ build_chain_in_clause(only_run_chains) }}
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
        {#- Detection uses inline de_output_hash (event_name + event_info) to suppress
            false positives where only classification columns changed (event_category,
            event_type). These don't affect the base table — views resolve them.
            NOT EXISTS checks if the prior SCD2 version had the same output hash — if so,
            the base table would produce byte-identical decoded_log, so detection is suppressed. -#}
        {%- set detection_check_query -%}
            SELECT
                COUNT(*) as detected_count,
                (SELECT COUNT(*) FROM {{ ref('gold_events_metadata') }} WHERE is_current = TRUE) as total_dim_count,
                COUNT(DISTINCT curr.effective_start_ts) as distinct_ts
            FROM {{ ref('gold_events_metadata') }} curr
            WHERE curr.is_current = TRUE
              AND curr.effective_start_ts > '{{ synced_through }}'
              {{ event_metadata_output_hash_not_exists(synced_through, ['event_name', 'event_info::varchar']) }}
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
            {#- Normal detection: fetch (topic_zero, indexed_topic_count) pairs
                with de_output_hash suppression (same filter as count query above) -#}
            {%- set new_events_query -%}
                SELECT curr.topic_zero, curr.indexed_topic_count
                FROM {{ ref('gold_events_metadata') }} curr
                WHERE curr.is_current = TRUE
                  AND curr.effective_start_ts > '{{ synced_through }}'
                  {{ event_metadata_output_hash_not_exists(synced_through, ['event_name', 'event_info::varchar']) }}
            {%- endset -%}
            {%- set new_events_result = run_query(new_events_query) -%}
            {%- if new_events_result | length > 0 -%}
                {%- set detected_event_topics = [] -%}
                {%- for i in range(new_events_result.columns[0].values() | length) -%}
                    {%- do detected_event_topics.append({
                        'topic_zero': new_events_result.columns[0].values()[i],
                        'itc': new_events_result.columns[1].values()[i] | int
                    }) -%}
                {%- endfor -%}
            {%- endif -%}
        {%- endif -%}
    {%- endif -%}
  {% endif %}

  {# --- Phase 1c: Detection logging (unified for both chain and event detection) --- #}
  {{ log("", info=true) }}
  {{ log("============================================================", info=true) }}
  {{ log("DECODED EVENTS: Detection Summary", info=true) }}
  {{ log("============================================================", info=true) }}
  {%- if only_run_chains | length > 0 %}
  {{ log("  ONLY RUN CHAINS: " ~ only_run_chains | join(", "), info=true) }}
  {%- endif %}
  {# Chain detection results #}
  {%- if enable_chain_detection %}
  {%- if detected_new_chains | length > 0 %}
  {{ log("  NEW CHAINS DETECTED: " ~ detected_new_chains | join(", "), info=true) }}
  {%- else %}
  {{ log("  Chain detection: No new chains", info=true) }}
  {%- endif %}
  {%- else %}
  {{ log("  Chain detection: DISABLED", info=true) }}
  {%- endif %}
  {# Event detection results #}
  {%- if enable_event_detection %}
  {%- if detection_skipped_reason == 'dim_rebuild' %}
  {{ log("  ⚠ EVENT DETECTION SKIPPED: " ~ detected_count ~ "/" ~ total_dim_count ~ " dim rows (" ~ (detected_count * 100 / total_dim_count) | round(0) ~ "%) changed — dim rebuild detected.", info=true) }}
  {{ log("    Timestamps: " ~ distinct_ts_count ~ " distinct. Proceeding with lookback-only. Post-hook will advance watermarks.", info=true) }}
  {%- elif detection_skipped_reason == 'too_many' %}
  {{ log("  ⚠ EVENT DETECTION SKIPPED: " ~ detected_count ~ "/" ~ total_dim_count ~ " events detected (safety cap: 10,000). Falling back to lookback-only.", info=true) }}
  {{ log("    For historical backfill, use fully_backfill_events.", info=true) }}
  {%- elif detected_event_topics | length > 0 %}
  {{ log("  DETECTED EVENTS: " ~ detected_event_topics | length ~ " (topic_zero, itc) pairs since " ~ synced_through, info=true) }}
  {%- else %}
  {{ log("  Event detection: None (synced through: " ~ synced_through ~ ")", info=true) }}
  {%- endif %}
  {%- else %}
  {{ log("  Event detection: DISABLED (watermarks frozen for existing chains)", info=true) }}
  {%- endif %}
  {%- if fully_backfill_chains | length > 0 %}
  {{ log("  BACKFILL CHAINS: " ~ fully_backfill_chains | join(", "), info=true) }}
  {%- endif %}
  {%- if fully_backfill_events | length > 0 %}
  {{ log("  BACKFILL EVENTS: " ~ fully_backfill_events | length ~ " event identifier(s)", info=true) }}
  {%- endif %}
  {{ log("============================================================", info=true) }}
  {{ log("", info=true) }}

    {# Bridge: materialize backfill events into temp table for CTE + pred filter alignment.
       Both filters reference this table via SQL subquery — single source of truth.
       See create_detected_events_bridge.sql for why this exists.
       When detection is disabled, detected_event_topics=[] so only manual
       fully_backfill_events flow through. #}
    {{ create_detected_events_bridge('_de_detected_events', fully_backfill_events, detected_event_topics) }}
{% endif %}

{# --- Phase 1c→1d: Bridge + render config --- #}
{# NOTE: this model's source CTE prunes ~0% of partitions on daily incrementals
   (~13 TB scanned per run, Snowflake QUERY_HISTORY 7-day average).

   Hypothesis (unverified by query plan inspection): the INNER JOIN to
   gold_events_metadata above the source WHERE forces Snowflake into a
   join-then-filter plan that defeats date pruning, regardless of whether the
   OR-bridge clause is present. The sibling fact_evm_address_balances has the
   same OR-bridge shape but no JOIN above its WHERE, and it prunes 87% — that
   structural diff is the only candidate explanation we found.

   Implication for future fixers: the SVM stablecoin bronze fix (PR #4308) —
   gating the OR when the bridge is empty — would NOT fully unblock pruning
   here. The proper fix likely requires pushing the date filter into a
   pre-JOIN CTE so the JOIN operates only on the lookback window. #}
{{ config(
    alias="decoded_events",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_event_date_pred_filter(lookback_days, fully_backfill_chains, only_run_chains, detected_events_table='_de_detected_events')
    ],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_XL', 'NEXTGEN_EVM_2XL')],
    post_hook=[
        "{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}",
        update_metadata_recency('events_metadata', 'decoded_events', 'GOLD.EVENTS_METADATA.events', only_run_chains, enable_var='enable_event_detection')
    ],
    snowflake_warehouse='NEXTGEN_EVM_XL',
    full_refresh=var("allow_full_refresh_evm_decoded_events", false),
    tags=["evm_core", "protect_from_full_refresh"],
    database="GOLD",
    schema="EVM",
    group="evm_core"
) }}

{# --- Phase 3a: Model SQL (becomes the CTAS staging table) --- #}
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
        {# GROUP BY on the join key prevents self-reinforcing duplicates.
           If the target has dupe rows (same tx_hash + event_index + chain_id),
           a bare SELECT would cause the downstream LEFT JOIN to fan out,
           propagating dupes into staging → INSERT → permanent dupes.
           GROUP BY collapses them. On unique data (steady state), the optimizer
           recognizes no aggregation is needed — effectively zero overhead. #}
        select
            transaction_hash,
            event_index,
            artemis_chain_id,
            max(pre_enrichment_hash) as existing_pre_enrichment_hash,
            max(decoded_log) as existing_decoded_log,
            max(decoded_log_status) as existing_decoded_log_status
        from {{ this }}
        where
            {{ build_chain_event_date_cte_filter(
                lookback_days, fully_backfill_chains,
                only_run_chains=only_run_chains,
                detected_events_table='_de_detected_events'
            ) }}
        group by transaction_hash, event_index, artemis_chain_id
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
    {# itc_expression: fact_evm_events does not have indexed_topic_count as a column.
       It IS derivable from the topics array: array_size(topics) - 1 gives the count
       of indexed parameters (topics[0] is the signature, topics[1..N] are indexed).
       This lets the CTE filter generate (topic_0, array_size(topics) - 1) IN (tuples)
       for grain-correct event filtering. #}
    where {{ build_chain_event_date_cte_filter(
        lookback_days, fully_backfill_chains,
        only_run_chains=only_run_chains,
        itc_expression='array_size(topics) - 1',
        detected_events_table='_de_detected_events'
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
        (data is not null and data != '0x') as has_event_data,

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
