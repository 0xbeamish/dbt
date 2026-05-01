{#
    Pre-Run Recency Bridge: snapshots the consumer's watermark from
    CORE.REGISTRY.metadata_recency into a session temp table BEFORE any
    post-hook runs.

    WHY THIS EXISTS:
      `update_metadata_recency` advances `synced_through_ts` in metadata_recency
      as a post-hook. `cleanup_orphan_token_transfers` (and any sibling cleanup
      macro) needs the PRE-update watermark to identify orphans correctly.

      Reading metadata_recency at post-hook execution time is order-dependent:
      if the cleanup post-hook runs after `update_metadata_recency` in the same
      hook list, it sees the AFTER value and computes the wrong window.

      This bridge captures the pre-update value at execute time (Phase 1b),
      before any post-hook fires. Cleanup macros read from this temp table
      instead of metadata_recency directly, decoupling correctness from
      post-hook ordering. Same idiom as `create_detected_events_bridge`.

    SCHEMA:
      Single column `recency_ts TIMESTAMP_NTZ`, single row.
      `'1970-01-01'::TIMESTAMP_NTZ` when the consumer has never synced — the
      cleanup macro's epoch guard will RETURN early in that case.

    GATING:
      Gated by enable_var (default 'enable_event_detection'). When detection
      is off, the cleanup macro is also off (skipped via no-op SELECT), so
      the bridge isn't needed and isn't created. This keeps non-detection
      runs cheap and unchanged.

    USAGE (in model execute block, before config()):
        {{ create_pre_run_recency_bridge(
            '_tt_pre_run_recency',
            'events_metadata',
            'token_transfers',
            only_run_chains
        ) }}

    See issue #4193.
#}

{% macro create_pre_run_recency_bridge(table_name, dimension_name, consumer_model, processed_chains=[], enable_var='enable_event_detection') %}
    {%- if execute and var(enable_var, false) -%}
        {%- set query -%}
            CREATE OR REPLACE TEMPORARY TABLE {{ table_name }} AS
            SELECT COALESCE(MIN(synced_through_ts), '1970-01-01'::TIMESTAMP_NTZ) AS recency_ts
            FROM CORE.REGISTRY.metadata_recency
            WHERE dimension_name = '{{ dimension_name }}'
              AND consumer_model = '{{ consumer_model }}'
              AND synced_through_ts > '1970-01-01'::TIMESTAMP_NTZ
              {%- if processed_chains | length > 0 %}
              AND chain IN ({{ "'" ~ (processed_chains | join("', '")) ~ "'" }})
              {%- endif %}
        {%- endset -%}
        {% do run_query(query) %}
    {%- endif -%}
{% endmacro %}
