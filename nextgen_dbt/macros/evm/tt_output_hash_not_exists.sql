{#
    NOT EXISTS subquery for tt_output_hash suppression.

    Suppresses false-positive detections in token_transfers where only non-output
    columns changed (e.g., event_type rename). Compares inline MD5 of
    (event_name, event_subtype) between the previous and current SCD2 versions.

    If the prior version had the same output hash, the base table would produce
    byte-identical rows — so detection is suppressed.

    Used in both the detection count query and the topic fetch query in
    fact_evm_token_transfers.sql. Extracted to avoid maintaining two copies.

    Args:
        synced_through: Watermark timestamp string (from metadata_recency)

    Usage:
        WHERE curr.is_current = TRUE
          AND curr.effective_start_ts > '{{ synced_through }}'
          {{ tt_output_hash_not_exists(synced_through) }}
#}

{% macro tt_output_hash_not_exists(synced_through) %}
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
{% endmacro %}
