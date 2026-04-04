-- depends_on: {{ ref('fact_evm_events') }}

{# ============================================================================
   EXECUTION ORDER (see models/core/evm/CLAUDE.md for full details)

   dbt renders this file twice. On the FIRST pass (parse, execute=False), it
   extracts config and builds the manifest — execute blocks are skipped, all
   runtime variables default to []. On the SECOND pass (run, execute=True),
   execute blocks fire run_query() calls against Snowflake, populating
   detection variables that flow into the config block.

   Phase 1 — JINJA RENDERING (execute=True)
     1a. Variable initialization + full refresh protection
     1b. Detection: USE WAREHOUSE, watermark lookup, NOT EXISTS count,
         topic fetch, orphan detection (all via run_query)
     1c. Detection logging
     1d. Config block renders — detected topics flow to pred filter + CTE filter,
         post-hooks render (but post-hook Jinja vars from 1b are NOT available
         in post-hooks because they compiled to strings at parse time)

   Phase 2 — PRE-HOOK
     2a. dynamic_warehouse_prehook: USE WAREHOUSE for model execution

   Phase 3 — MODEL EXECUTION (inside BEGIN/COMMIT transaction)
     3a. CREATE TEMP TABLE (CTAS staging — the SELECT query below)
     3b. DELETE from target WHERE unique_key IN (staging) AND pred_filter
     3c. INSERT INTO target FROM staging
     3d. COMMIT

   Phase 4 — POST-HOOKS (sequential, outside transaction)
     4a. cleanup_orphan_token_transfers: EXECUTE IMMEDIATE with its own
         watermark lookup + DELETE (independent of Phase 1b variables)
     4b. set_clustering_key: ALTER TABLE CLUSTER BY
     4c. update_metadata_recency: advances synced_through_ts watermark
   ============================================================================ #}

{# --- Phase 1a: Variable initialization --- #}
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_evm_token_transfers", false) %}
{% set lookback_days = 3 if (_protected and _raw_lookback is none) else _raw_lookback %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}
{% set fully_backfill_events = var('fully_backfill_events', []) %}
{% set fully_backfill_contracts = var('fully_backfill_contracts', []) %}
{% set rules = token_transfer_extraction_config() %}
{{ validate_token_transfer_extraction_coverage() }}
{% set only_run_chains = var('only_run_chains', []) %}

{# --- Phase 1b: Detection (execute-time only) --- #}
{% set detected_event_topics = [] %}
{% set orphan_events = [] %}
{% if is_incremental() and needs_model_build() %}
    {%- set recency_relation = adapter.get_relation(
        database='CORE', schema='REGISTRY', identifier='metadata_recency'
    ) -%}

    {%- if recency_relation is not none -%}
        {{ set_detection_warehouse('NEXTGEN_EVM_LARGE') }}

        {%- if only_run_chains | length > 0 -%}
            {%- set missing_check_query -%}
                SELECT COUNT(*) FROM CORE.REGISTRY.metadata_recency
                WHERE dimension_name = 'events_metadata'
                  AND consumer_model = 'token_transfers'
                  AND chain IN ({{ "'" ~ (only_run_chains | join("', '")) ~ "'" }})
            {%- endset -%}
            {%- set found_count = run_query(missing_check_query).columns[0].values()[0] -%}
            {%- if found_count | int < only_run_chains | length -%}
                {{ log("", info=true) }}
                {{ log("  ⚠ WARNING: " ~ (only_run_chains | length - found_count | int) ~ " chain(s) missing from metadata_recency. Run: dbt run -s int_metadata_recency", info=true) }}
                {{ log("", info=true) }}
            {%- endif -%}
        {%- endif -%}

        {%- set recency_query -%}
            SELECT COALESCE(MIN(synced_through_ts), '1970-01-01'::TIMESTAMP_NTZ)
            FROM CORE.REGISTRY.metadata_recency
            WHERE dimension_name = 'events_metadata'
              AND consumer_model = 'token_transfers'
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

    {%- set detection_skipped_reason = none -%}
    {%- if synced_through != '1970-01-01' and synced_through | string != '1970-01-01 00:00:00' -%}
        {#- Detection uses inline tt_output_hash (event_name + event_subtype) to suppress
            false positives where only non-output columns changed (e.g. event_type rename).
            NOT EXISTS checks if the prior SCD2 version had the same output hash — if so,
            the base table would produce byte-identical rows, so detection is suppressed. -#}
        {%- set detection_check_query -%}
            SELECT
                COUNT(*) as detected_count,
                (SELECT COUNT(*) FROM {{ ref('gold_events_metadata') }} WHERE is_current = TRUE AND event_category = 'token_transfer') as total_dim_count,
                COUNT(DISTINCT curr.effective_start_ts) as distinct_ts
            FROM {{ ref('gold_events_metadata') }} curr
            WHERE curr.is_current = TRUE
              AND curr.event_category = 'token_transfer'
              AND curr.effective_start_ts > '{{ synced_through }}'
              AND NOT EXISTS (
                  SELECT 1
                  FROM {{ ref('gold_events_metadata') }} prev
                  WHERE prev.artemis_event_id = curr.artemis_event_id
                    AND prev.is_current = FALSE
                    AND prev.effective_end_ts >= '{{ synced_through }}'
                    AND prev.event_category = 'token_transfer'
                    AND md5(concat_ws('|', coalesce(prev.event_name, ''), coalesce(prev.event_subtype, '')))
                        = md5(concat_ws('|', coalesce(curr.event_name, ''), coalesce(curr.event_subtype, '')))
              )
        {%- endset -%}
        {%- set check_result = run_query(detection_check_query) -%}
        {%- set detected_count = check_result.columns[0].values()[0] | int -%}
        {%- set total_dim_count = check_result.columns[1].values()[0] | int -%}
        {%- set distinct_ts_count = check_result.columns[2].values()[0] | int -%}

        {%- if detected_count == 0 -%}
            {#- Nothing to detect -#}
        {%- elif total_dim_count > 0 and detected_count > total_dim_count * 0.5 -%}
            {%- set detection_skipped_reason = 'dim_rebuild' -%}
        {%- elif detected_count > 10000 -%}
            {%- set detection_skipped_reason = 'too_many' -%}
        {%- else -%}
            {%- set new_events_query -%}
                SELECT curr.topic_zero
                FROM {{ ref('gold_events_metadata') }} curr
                WHERE curr.is_current = TRUE
                  AND curr.event_category = 'token_transfer'
                  AND curr.effective_start_ts > '{{ synced_through }}'
                  AND NOT EXISTS (
                      SELECT 1
                      FROM {{ ref('gold_events_metadata') }} prev
                      WHERE prev.artemis_event_id = curr.artemis_event_id
                        AND prev.is_current = FALSE
                        AND prev.effective_end_ts >= '{{ synced_through }}'
                        AND prev.event_category = 'token_transfer'
                        AND md5(concat_ws('|', coalesce(prev.event_name, ''), coalesce(prev.event_subtype, '')))
                            = md5(concat_ws('|', coalesce(curr.event_name, ''), coalesce(curr.event_subtype, '')))
                  )
            {%- endset -%}
            {%- set new_events_result = run_query(new_events_query) -%}
            {%- if new_events_result | length > 0 -%}
                {%- set detected_event_topics = new_events_result.columns[0].values() | list -%}
            {%- endif -%}
        {%- endif -%}

        {#- Orphan detection: find events reclassified AWAY from token_transfer since last sync.
            These events are invisible to the main detection query (which filters event_category = 'token_transfer')
            because the current SCD2 version no longer matches.

            Orphan cleanup is handled via post-hook DELETE (not via the backfill machinery) because
            dbt's delete+insert scopes DELETE by unique_key IN (staging). Since the dim join filters
            out reclassified events, staging has zero rows for orphan topics — the unique_key subquery
            can't reach historical orphan rows. A direct post-hook DELETE bypasses this limitation. -#}
        {%- if detection_skipped_reason is none -%}
            {%- set orphan_query -%}
                SELECT DISTINCT prev.artemis_event_id
                FROM {{ ref('gold_events_metadata') }} prev
                INNER JOIN {{ ref('gold_events_metadata') }} curr
                    ON prev.artemis_event_id = curr.artemis_event_id
                    AND curr.is_current = TRUE
                WHERE prev.event_category = 'token_transfer'
                  AND curr.event_category != 'token_transfer'
                  AND prev.is_current = FALSE
                  AND prev.effective_end_ts > '{{ synced_through }}'
                  AND prev.effective_end_ts < to_timestamp_ntz('9999-12-31')
            {%- endset -%}
            {%- set orphan_result = run_query(orphan_query) -%}
            {%- set orphan_events = orphan_result.columns[0].values() | list if orphan_result | length > 0 else [] -%}
        {%- else -%}
            {%- set orphan_events = [] -%}
        {%- endif -%}
    {%- endif -%}

    {{ log("", info=true) }}
    {{ log("============================================================", info=true) }}
    {{ log("TOKEN TRANSFERS: Model-Level Detection", info=true) }}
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
    {%- if orphan_events | length > 0 %}
    {{ log("  ORPHAN CLEANUP: " ~ orphan_events | length ~ " artemis_event_id(s) reclassified away from token_transfer", info=true) }}
    {%- endif %}
    {%- if fully_backfill_chains | length > 0 %}
    {{ log("  BACKFILL CHAINS: " ~ fully_backfill_chains | join(", "), info=true) }}
    {%- endif %}
    {%- if fully_backfill_events | length > 0 %}
    {{ log("  BACKFILL EVENTS: " ~ fully_backfill_events | length ~ " topic_0s", info=true) }}
    {%- endif %}
    {%- if fully_backfill_contracts | length > 0 %}
    {{ log("  BACKFILL CONTRACTS: " ~ fully_backfill_contracts | length ~ " contract_addresses", info=true) }}
    {%- endif %}
    {{ log("============================================================", info=true) }}
    {{ log("", info=true) }}
{% endif %}

{# --- Phase 1c→1d: Combine detections, render config --- #}
{% set all_backfill_events = fully_backfill_events + (detected_event_topics | list) %}

{{ config(
    alias="token_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_contract_date_pred_filter(lookback_days, fully_backfill_chains, all_backfill_events, fully_backfill_contracts, only_run_chains)
    ],
    post_hook=[
        cleanup_orphan_token_transfers('token_transfers', only_run_chains),
        "{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}",
        update_metadata_recency('events_metadata', 'token_transfers', 'GOLD.EVENTS_METADATA.events', only_run_chains)
    ],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    enabled=true,
    full_refresh=var("allow_full_refresh_evm_token_transfers", false),
    tags=["evm_core", "protect_from_full_refresh"],
    database="GOLD",
    schema="EVM",
    group="evm_core"
) }}

{# --- Phase 3a: Model SQL (becomes the CTAS staging table) --- #}
-- GOLD.EVM: Unified token transfers — pure extraction
--
-- Reads from decoded_events, extracts from/to/amount_raw via config-driven rules.
-- Zero dim joins — this table contains only on-chain facts.
--
-- Decimals resolution (amount_native), pricing (amount_usd, price_usd, token_symbol),
-- and all dim enrichment are computed in vw_evm_token_transfers_enriched.
-- This fully decouples dimension corrections from transfer extraction: any
-- decimals fix, pricing update, or dim reclassification is reflected instantly
-- via view requery, never requiring a table rebuild.
--
-- Dimensional enrichment (event classification, protocol contracts, address labels)
-- also pushed to views:
--   - vw_evm_token_transfers_enriched (pricing + events_metadata + protocol_contracts)
--   - vw_evm_token_transfers_labeled (address labels — scaffolded, dim not yet built)
--   - vw_evm_token_transfers_asof (SCD2 temporal labels)
--
-- Column order mirrors decoded_events for consistency.
--
-- ADDRESS NORMALIZATION: All addresses are guaranteed lowercase from the Bronze layer
-- (LOWER() applied at ingestion). No LOWER() in joins here — this is intentional,
-- not an omission. The Bronze guarantee is enforced upstream.

with token_transfers_raw as (
    select
        de.block_timestamp,
        de.block_date,
        de.block_number,
        de.transaction_hash,
        de.transaction_index,
        de.event_index,
        de.contract_address,
        de.topic_0,
        de.tx_from_address,
        de.decoded_log,
        de.artemis_chain_id,
        de.chain,
        de.vm_type,
        de.source_system,
        de.ingested_at,
        de.source_row_hash as upstream_source_row_hash,
        ed.artemis_event_id,
        ed.event_name,
        ed.event_type,
        ed.event_subtype,

        {{ build_token_transfer_extraction('from_expr', rules) }} as from_address_raw,
        {{ build_token_transfer_extraction('to_expr', rules) }} as to_address_raw,
        {{ build_token_transfer_extraction('amount_expr', rules) }}::number(38,0) as amount_raw

    from {{ ref("fact_evm_decoded_events") }} de
    inner join {{ ref("gold_events_metadata") }} ed
        on de.topic_0 = ed.topic_zero
        and de.indexed_topic_count = ed.indexed_topic_count
        and ed.is_current = true
    where ed.event_category = 'token_transfer'
        and de.has_event_data
        and {{ build_chain_contract_date_cte_filter(lookback_days, fully_backfill_chains, all_backfill_events, fully_backfill_contracts, detect_new_chains=true, detect_new_events=false, only_run_chains=only_run_chains) }}
),

standardized_transfers as (
    select
        block_timestamp,
        block_date,
        block_number,
        transaction_hash,
        transaction_index,
        event_index,
        contract_address,
        topic_0,
        artemis_event_id,
        event_name,
        from_address_raw as from_address,
        to_address_raw as to_address,
        amount_raw,

        {# transfer_category: dim-provided event_subtype when available (targeted
           signatures like Tether Issue/Redeem where the semantic is known at the
           signature level), then address-based detection for standard Transfer events
           where mint/burn depends on the actual from/to addresses. #}
        case
            when event_subtype = 'mint' then 'mint'
            when event_subtype = 'burn' then 'burn'
            when from_address_raw = '0x0000000000000000000000000000000000000000'
                then 'mint'
            when to_address_raw = '0x0000000000000000000000000000000000000000'
                then 'burn'
            else 'transfer'
        end as transfer_category,

        artemis_chain_id,
        chain,
        vm_type,
        source_system,
        ingested_at,
        upstream_source_row_hash

    from token_transfers_raw
),

final_transfers as (
    select
        -- CHAIN IDENTITY (mirrors decoded_events cols 1-3)
        st.chain,
        st.artemis_chain_id,
        st.vm_type,

        -- BLOCK CONTEXT (mirrors decoded_events cols 4-6)
        st.block_date,
        st.block_timestamp,
        st.block_number,

        -- TRANSACTION + EVENT IDENTITY
        st.transaction_hash,
        st.transaction_index,
        st.event_index,

        -- EVENT IDENTITY
        st.contract_address,
        st.topic_0,
        st.artemis_event_id,
        st.event_name,

        -- TOKEN TRANSFER EXTRACTION (pure on-chain facts, no dim joins)
        st.from_address,
        st.to_address,
        st.amount_raw,
        st.transfer_category,

        -- PIPELINE METADATA
        st.source_system,
        st.ingested_at,
        md5(concat_ws('|',
            st.upstream_source_row_hash,
            st.from_address,
            st.to_address,
            coalesce(st.amount_raw::varchar, '')
        )) as source_row_hash

    from standardized_transfers st
)

select * from final_transfers
