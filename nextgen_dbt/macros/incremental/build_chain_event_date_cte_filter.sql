{% macro build_chain_event_date_cte_filter(
    lookback_days,
    fully_backfill_chains=[],
    date_column='block_date',
    table_alias=none,
    detect_new_chains=false,
    detect_new_events=false,
    only_run_chains=[],
    itc_expression='indexed_topic_count',
    detected_events_table=none
) %}
    {#-
        Builds WHERE clause filter for CTEs with date-based incremental logic.
        Paired with build_chain_event_date_pred_filter (target-side DELETE predicate).

        Supports:
          - Standard lookback window filtering
          - Backfill chain overrides
          - Backfill event overrides via detected_events_table (bridge temp table)
          - Optional compile-time detection of new chains (target inspection)
          - Optional compile-time detection of new events (chain-level metadata recency)
          - only_run_chains: Restricts processing to specific chains

        EVENT BACKFILL:
          detected_events_table references a session temp table created by
          create_detected_events_bridge(). Both CTE and pred filter reference
          the same table — single source of truth for event backfill.

        Detection (when enabled):
          - New chains: compares chain identifiers in source vs {{ this }}
          - New events: compares gold_events_metadata effective_start_ts vs chain-level synced_through_ts
          - Detected chains/events are appended to the backfill lists, widening the WHERE

        When lookback_days is none (--full-refresh), returns 1=1 to load all data.

        Args:
            lookback_days: Number of days to look back (exact, no buffer added), or none for all data
            fully_backfill_chains: List of chain names to force full reprocessing
            date_column: Column name for date filtering (default: 'block_date')
            table_alias: Optional table alias prefix (e.g., "e" → "e.block_date")
            detect_new_chains: Run compile-time target inspection for new chains (default: false)
            detect_new_events: Run compile-time metadata recency check for new events (default: false)
            only_run_chains: List of chain names to restrict processing to (default: [])
            itc_expression: Column or expression for indexed_topic_count
            detected_events_table: Name of session temp table with (topic_zero, indexed_topic_count) pairs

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
    {#- Full refresh or no lookback: load all data, but still restrict to only_run_chains if set -#}
    {%- if only_run_chains | length > 0 -%}
    {{ prefix }}chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
    {%- else -%}
    1=1
    {%- endif -%}
    {%- else -%}

        {#- Compile-time detection: widen backfill lists with auto-detected chains/events -#}
        {%- set detected_chains = [] -%}
        {%- set detected_topic_0s = [] -%}

        {%- if needs_model_build() and (detect_new_chains or detect_new_events) -%}

            {%- if detect_new_chains -%}
                {#- Target inspection: find chains in source not yet in target -#}
                {%- set detected_chain_labels = [] -%}

                {%- set existing_chains_query -%}
                    SELECT DISTINCT chain FROM {{ this }}
                {%- endset -%}
                {%- set existing_chains = run_query(existing_chains_query).columns[0].values() -%}

                {%- set source_chains_query -%}
                    SELECT DISTINCT chain, artemis_chain_id FROM {{ ref('fact_evm_events') }}
                    WHERE block_date >= DATEADD(day, -{{ lookback_days }}, SYSDATE()::date)
                    {%- if only_run_chains | length > 0 %}
                    AND chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
                    {%- endif %}
                {%- endset -%}
                {%- set source_results = run_query(source_chains_query) -%}

                {%- for i in range(source_results.columns[0].values() | length) -%}
                    {%- set chain_name = source_results.columns[0].values()[i] -%}
                    {%- set chain_id = source_results.columns[1].values()[i] -%}
                    {%- if chain_name not in existing_chains -%}
                        {%- do detected_chains.append(chain_name) -%}
                        {%- do detected_chain_labels.append(chain_name ~ " (" ~ chain_id ~ ")") -%}
                    {%- endif -%}
                {%- endfor -%}
            {%- endif -%}

            {%- if detect_new_events -%}
                {#- Chain-level metadata recency: find events added since last sync -#}
                {#- Uses adapter.get_relation (not ref) to avoid creating a dbt dependency
                    that would rebuild int_metadata_recency before decoded_events runs,
                    resetting synced_through_ts and hiding new events. -#}
                {%- set recency_relation = adapter.get_relation(
                    database='CORE', schema='REGISTRY', identifier='metadata_recency'
                ) -%}

                {%- if recency_relation is not none -%}
                    {#- Query MIN(synced_through_ts), excluding epoch chains.
                        Epoch chains are brand new — new-chain detection handles them.
                        Including them drags MIN to epoch, detecting ALL events (200K+ IN clause limit). -#}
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

                {#- Detect events with effective_start_ts > synced_through (covers new events AND dim changes) -#}
                {#- Skip when synced_through is epoch (all chains are new → no meaningful baseline) -#}
                {%- if synced_through != '1970-01-01' and synced_through | string != '1970-01-01 00:00:00' -%}
                    {%- set new_events_query -%}
                        SELECT topic_zero, indexed_topic_count
                        FROM {{ ref('gold_events_metadata') }}
                        WHERE is_current = TRUE
                        AND effective_start_ts > '{{ synced_through }}'
                    {%- endset -%}
                    {%- set new_events_result = run_query(new_events_query) -%}
                    {%- if new_events_result | length > 0 -%}
                        {%- set detected_topic_0s = [] -%}
                        {%- for i in range(new_events_result.columns[0].values() | length) -%}
                            {%- do detected_topic_0s.append({'topic_zero': new_events_result.columns[0].values()[i], 'itc': new_events_result.columns[1].values()[i] | int}) -%}
                        {%- endfor -%}
                    {%- endif -%}
                {%- endif -%}
            {%- endif -%}

            {#- Log detections -#}
            {{ log("", info=true) }}
            {{ log("============================================================", info=true) }}
            {{ log("CTE FILTER: Compile-Time Detection", info=true) }}
            {{ log("============================================================", info=true) }}

            {%- if only_run_chains | length > 0 -%}
                {{ log("  ONLY RUN CHAINS: " ~ only_run_chains | join(", "), info=true) }}
            {%- endif -%}

            {%- if detect_new_chains -%}
                {%- if detected_chains | length > 0 -%}
                    {{ log("  NEW CHAINS (target inspection): " ~ detected_chain_labels | join(", "), info=true) }}
                {%- else -%}
                    {{ log("  New chains: None detected", info=true) }}
                {%- endif -%}
            {%- endif -%}

            {%- if detect_new_events -%}
                {%- if detected_topic_0s | length > 0 -%}
                    {{ log("  NEW EVENTS (metadata recency): " ~ detected_topic_0s | length ~ " (topic_zero, itc) pairs since " ~ synced_through, info=true) }}
                {%- else -%}
                    {{ log("  New events: None detected (synced through: " ~ synced_through ~ ")", info=true) }}
                {%- endif -%}
            {%- endif -%}

            {%- if fully_backfill_chains | length > 0 -%}
                {{ log("  BACKFILL CHAINS: " ~ fully_backfill_chains | join(", "), info=true) }}
            {%- endif -%}
            {%- if detected_events_table is not none -%}
                {{ log("  BACKFILL EVENTS: via bridge table " ~ detected_events_table, info=true) }}
            {%- endif -%}

            {{ log("============================================================", info=true) }}
            {{ log("", info=true) }}
        {%- endif -%}

        {#- Generate WHERE clause -#}
        {#- When only_run_chains is set, wrap OR clauses in parens and AND with chain filter -#}
        {%- set has_or_clauses = (detected_chains | length > 0) or (detected_topic_0s | length > 0) or (fully_backfill_chains | length > 0) or (detected_events_table is not none) -%}
        {%- if only_run_chains | length > 0 and has_or_clauses %}
    (
        {%- endif %}
    (
        {{ prefix }}{{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    )
        {%- if detected_chains | length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (detected_chains | join("', '")) ~ "'" }})
        {%- endif %}
        {%- if detected_topic_0s | length > 0 %}
    OR {{ format_event_identifier_filter(detected_topic_0s, prefix ~ 'topic_0', prefix ~ itc_expression) }}
        {%- endif %}
        {%- if fully_backfill_chains | length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (fully_backfill_chains | map('lower') | list | join("', '")) ~ "'" }})
        {%- endif %}
        {%- if detected_events_table is not none %}
    OR ({{ prefix }}topic_0, {{ prefix }}{{ itc_expression }}) IN (
        SELECT topic_zero, indexed_topic_count FROM {{ detected_events_table }}
    )
        {%- endif %}
        {%- if only_run_chains | length > 0 and has_or_clauses %}
    )
        {%- endif %}
        {%- if only_run_chains | length > 0 %}
    AND {{ prefix }}chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
        {%- endif %}
    {%- endif -%}
{% endmacro %}
