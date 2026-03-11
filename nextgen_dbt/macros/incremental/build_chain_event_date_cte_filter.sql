{% macro build_chain_event_date_cte_filter(
    lookback_days,
    fully_backfill_chains=[],
    fully_backfill_events=[],
    date_column='block_date',
    table_alias=none,
    detect_new_chains=false,
    detect_new_events=false
) %}
    {#-
        Builds WHERE clause filter for CTEs with date-based incremental logic.
        Paired with build_chain_event_date_pred_filter (target-side MERGE predicate).

        Supports:
          - Standard lookback window filtering
          - Backfill chain/event overrides
          - Optional compile-time detection of new chains (target inspection)
          - Optional compile-time detection of new events (metadata recency)

        Detection (when enabled):
          - New chains: compares artemis_chain_id in source vs {{ this }}
          - New events: compares gold_events_metadata effective_start_ts vs synced_through_ts
          - Detected chains/events are appended to the backfill lists, widening the WHERE

        When lookback_days is none (--full-refresh), returns 1=1 to load all data.

        Args:
            lookback_days: Number of days to look back (exact, no buffer added), or none for all data
            fully_backfill_chains: List of chain names to force full reprocessing
            fully_backfill_events: List of topic_0 hashes to force full reprocessing
            date_column: Column name for date filtering (default: 'block_date')
            table_alias: Optional table alias prefix (e.g., "e" → "e.block_date")
            detect_new_chains: Run compile-time target inspection for new chains (default: false)
            detect_new_events: Run compile-time metadata recency check for new events (default: false)

        Returns:
            SQL WHERE clause conditions (without "WHERE" keyword)
    -#}
    {%- set prefix = table_alias ~ "." if table_alias else "" -%}

    {#- Determine if we're in incremental mode, handling run-operation context where 'this' is undefined -#}
    {%- if this is defined -%}
        {%- set in_incremental_mode = is_incremental() -%}
    {%- else -%}
        {%- set in_incremental_mode = lookback_days is not none -%}
    {%- endif -%}

    {%- if not in_incremental_mode or lookback_days is none -%}
    {#- Full refresh or no lookback: Load everything -#}
    1=1
    {%- else -%}

        {#- Compile-time detection: widen backfill lists with auto-detected chains/events -#}
        {%- set detected_chains = [] -%}
        {%- set detected_topic_0s = [] -%}

        {%- if execute and (detect_new_chains or detect_new_events) -%}

            {%- if detect_new_chains -%}
                {#- Target inspection: find chains in source not yet in target -#}
                {%- set existing_chains_query -%}
                    SELECT DISTINCT artemis_chain_id FROM {{ this }}
                {%- endset -%}
                {%- set existing_chains = run_query(existing_chains_query).columns[0].values() -%}

                {%- set source_chains_query -%}
                    SELECT DISTINCT artemis_chain_id FROM {{ ref('fact_evm_events') }}
                    WHERE block_date >= DATEADD(day, -{{ lookback_days }}, SYSDATE()::date)
                {%- endset -%}
                {%- set source_chains = run_query(source_chains_query).columns[0].values() -%}

                {%- for chain in source_chains -%}
                    {%- if chain not in existing_chains -%}
                        {%- do detected_chains.append(chain) -%}
                    {%- endif -%}
                {%- endfor -%}
            {%- endif -%}

            {%- if detect_new_events -%}
                {#- Metadata recency: find events added since last sync -#}
                {#- Uses adapter.get_relation (not ref) to avoid creating a dbt dependency
                    that would rebuild int_metadata_recency before decoded_events runs,
                    resetting synced_through_ts and hiding new events. -#}
                {%- set recency_relation = adapter.get_relation(
                    database='CORE', schema='REGISTRIES', identifier='metadata_recency'
                ) -%}

                {%- if recency_relation is not none -%}
                    {%- set recency_query -%}
                        SELECT COALESCE(synced_through_ts, '1970-01-01'::TIMESTAMP_NTZ)
                        FROM CORE.REGISTRIES.metadata_recency
                        WHERE dimension_name = 'events_metadata'
                          AND consumer_model = 'decoded_events'
                    {%- endset -%}
                    {%- set recency_result = run_query(recency_query) -%}
                    {%- set synced_through = recency_result.columns[0].values()[0] if recency_result | length > 0 else '1970-01-01' -%}
                {%- else -%}
                    {%- set synced_through = '1970-01-01' -%}
                {%- endif -%}

                {%- set new_events_query -%}
                    SELECT topic_zero
                    FROM {{ ref('gold_events_metadata') }}
                    WHERE is_current = TRUE
                    AND effective_start_ts > '{{ synced_through }}'
                {%- endset -%}
                {%- set new_events_result = run_query(new_events_query) -%}
                {%- if new_events_result | length > 0 -%}
                    {%- set detected_topic_0s = new_events_result.columns[0].values() -%}
                {%- endif -%}
            {%- endif -%}

            {#- Log detections -#}
            {{ log("", info=true) }}
            {{ log("============================================================", info=true) }}
            {{ log("DECODED EVENTS: Compile-Time Detection", info=true) }}
            {{ log("============================================================", info=true) }}

            {%- if detect_new_chains -%}
                {%- if detected_chains | length > 0 -%}
                    {{ log("  NEW CHAINS (target inspection): " ~ detected_chains | join(", "), info=true) }}
                {%- else -%}
                    {{ log("  New chains: None detected", info=true) }}
                {%- endif -%}
            {%- endif -%}

            {%- if detect_new_events -%}
                {%- if detected_topic_0s | length > 0 -%}
                    {{ log("  NEW EVENTS (metadata recency): " ~ detected_topic_0s | length ~ " topic_0s since " ~ synced_through, info=true) }}
                {%- else -%}
                    {{ log("  New events: None detected (synced through: " ~ synced_through ~ ")", info=true) }}
                {%- endif -%}
            {%- endif -%}

            {%- if fully_backfill_chains | length > 0 -%}
                {{ log("  BACKFILL CHAINS: " ~ fully_backfill_chains | join(", "), info=true) }}
            {%- endif -%}
            {%- if fully_backfill_events | length > 0 -%}
                {{ log("  BACKFILL EVENTS: " ~ fully_backfill_events | length ~ " topic_0s", info=true) }}
            {%- endif -%}

            {{ log("============================================================", info=true) }}
            {{ log("", info=true) }}
        {%- endif -%}

        {#- Generate WHERE clause -#}
    (
        {{ prefix }}{{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    )
        {%- if detected_chains | length > 0 %}
    OR {{ prefix }}artemis_chain_id IN ({{ detected_chains | map("tojson") | join(", ") }})
        {%- endif %}
        {%- if detected_topic_0s | length > 0 %}
    OR {{ prefix }}topic_0 IN ({{ detected_topic_0s | map("tojson") | join(", ") }})
        {%- endif %}
        {%- if fully_backfill_chains | length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (fully_backfill_chains | map('lower') | list | join("', '")) ~ "'" }})
        {%- endif %}
        {%- if fully_backfill_events | length > 0 %}
    OR {{ prefix }}topic_0 IN ({{ get_forced_event_topics_sql(fully_backfill_events) }})
        {%- endif %}
    {%- endif -%}
{% endmacro %}
