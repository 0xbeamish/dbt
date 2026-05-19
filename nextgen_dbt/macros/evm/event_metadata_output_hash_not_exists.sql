{#
    NOT EXISTS subquery for output-hash suppression on gold_events_metadata.

    Used by both `fact_evm_decoded_events` and `fact_evm_token_transfers` detection
    blocks to suppress false-positive detections where only non-output dim columns
    changed (e.g. an event_type rename, an event_category re-routing). If the prior
    SCD2 version's output-driving columns hash identically to the current version,
    the base table would produce byte-identical rows — so detection is suppressed.

    Without this, classification-only dim churn triggers full-history backfills
    over billions of rows for zero output delta. On 2026-04-04, 570/571 detected
    decoded_events dim changes were classification-only — without suppression that
    would have driven a 14+ TB scan that spilled 1 TB to disk.

    What affects output vs. what is view-resolved:

    | Pipeline            | Output columns (hash on these)        | View-resolved (ignore)             |
    |---------------------|---------------------------------------|------------------------------------|
    | fact_evm_decoded_events  | event_name, event_info (ABI)     | event_category, event_type, event_subtype |
    | fact_evm_token_transfers | event_name, event_subtype        | event_type, event_category         |

    Args:
        synced_through:  Watermark timestamp string (from metadata_recency).
                         Interpolated unescaped into a SQL string literal — caller
                         must pass a compile-time literal, NOT a runtime value.

        output_columns:  List of column expressions that determine base-table output.
                         Each element is interpolated unescaped as `prev.<expr>` /
                         `curr.<expr>` inside `coalesce(..., '')`. Pass raw SQL
                         fragments including casts (e.g. `'event_info::varchar'`).
                         Do not pass user-controlled values.

        event_category:  Optional. When set, adds `AND prev.event_category = '<value>'`
                         to scope the lookup. Interpolated unescaped — same constraint
                         as above. Omit (or pass `none`) to skip the predicate.

    Usage in decoded_events (no category filter):
        WHERE curr.is_current = TRUE
          AND curr.effective_start_ts > '{{ synced_through }}'
          {{ event_metadata_output_hash_not_exists(
                 synced_through,
                 ['event_name', 'event_info::varchar']) }}

    Usage in token_transfers (token_transfer category only):
        WHERE curr.is_current = TRUE
          AND curr.event_category = 'token_transfer'
          AND curr.effective_start_ts > '{{ synced_through }}'
          {{ event_metadata_output_hash_not_exists(
                 synced_through,
                 ['event_name', 'event_subtype'],
                 event_category='token_transfer') }}
#}
{% macro event_metadata_output_hash_not_exists(synced_through, output_columns, event_category=none) %}
              AND NOT EXISTS (
                  SELECT 1
                  FROM {{ ref('gold_events_metadata') }} prev
                  WHERE prev.artemis_event_id = curr.artemis_event_id
                    AND prev.is_current = FALSE
                    AND prev.effective_end_ts >= '{{ synced_through }}'
                    {%- if event_category is not none %}
                    AND prev.event_category = '{{ event_category }}'
                    {%- endif %}
                    AND md5(concat_ws('|', {% for col in output_columns %}coalesce(prev.{{ col }}, ''){% if not loop.last %}, {% endif %}{% endfor %}))
                        = md5(concat_ws('|', {% for col in output_columns %}coalesce(curr.{{ col }}, ''){% if not loop.last %}, {% endif %}{% endfor %}))
              )
{% endmacro %}
