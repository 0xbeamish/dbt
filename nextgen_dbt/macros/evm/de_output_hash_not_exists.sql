{#
    NOT EXISTS subquery for decoded_events output-hash suppression.

    Suppresses false-positive detections where only classification columns changed
    (event_category, event_type, event_subtype) but the columns that affect
    decoded_events base table output (event_name, event_info) stayed the same.

    Without this, a classification-only dim change (e.g., reclassifying an event
    from 'other' to 'swap') triggers a full-history backfill for that
    (topic_zero, itc) pair — scanning billions of rows to produce byte-identical
    decoded_log output. On 2026-04-04, 570/571 detected changes were
    classification-only, causing a 14+ TB scan that spilled 1 TB to disk.

    What affects decoded_events base table output:
      - event_name  → included in pre_enrichment_hash
      - event_info  → ABI definition, drives UDF decode output

    What does NOT affect output (view-resolved):
      - event_category, event_type, event_subtype

    Parallel to tt_output_hash_not_exists for token_transfers, which compares
    md5(event_name || event_subtype) — the columns that affect extraction output.

    Args:
        synced_through: Watermark timestamp string (from metadata_recency)

    Usage:
        WHERE curr.is_current = TRUE
          AND curr.effective_start_ts > '{{ synced_through }}'
          {{ de_output_hash_not_exists(synced_through) }}
#}

{% macro de_output_hash_not_exists(synced_through) %}
              AND NOT EXISTS (
                  SELECT 1
                  FROM {{ ref('gold_events_metadata') }} prev
                  WHERE prev.artemis_event_id = curr.artemis_event_id
                    AND prev.is_current = FALSE
                    AND prev.effective_end_ts >= '{{ synced_through }}'
                    AND md5(concat_ws('|', coalesce(prev.event_name, ''), coalesce(prev.event_info::varchar, '')))
                        = md5(concat_ws('|', coalesce(curr.event_name, ''), coalesce(curr.event_info::varchar, '')))
              )
{% endmacro %}
