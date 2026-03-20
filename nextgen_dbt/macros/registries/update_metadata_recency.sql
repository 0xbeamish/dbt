{% macro update_metadata_recency(dimension_name, consumer_model, dimension_fqn, processed_chains=[]) %}
{#-
    Post-hook macro to update metadata recency after a consuming model completes.

    Sets synced_through_ts to the current max(effective_start_ts) from the dimension.
    This ensures the next run can detect any dimension entries added after this point.

    Chain-level updates: When processed_chains is non-empty, only updates rows for
    those chains. When empty, updates all rows for the (dimension, consumer) pair.

    If the recency table doesn't exist yet, skips the update silently.
    To initialize: dbt run -s int_metadata_recency

    Args:
        dimension_name: Upstream dimension (e.g., 'events_metadata')
        consumer_model: Downstream model that consumed it (e.g., 'decoded_events')
        dimension_fqn: Fully qualified name of the gold dimension view (e.g., 'GOLD.EVENTS_METADATA.events')
        processed_chains: List of chain names that were processed (empty = all)

    NOTE: Uses hardcoded FQNs because post-hooks execute as raw SQL in
    EXECUTE IMMEDIATE blocks where {{ ref() }} does not resolve.
    These FQNs match the database/schema config in dbt_project.yml.
-#}

EXECUTE IMMEDIATE $$
DECLARE
    table_exists BOOLEAN;
BEGIN
    -- Check if recency table exists
    SELECT COUNT(*) > 0 INTO table_exists
    FROM CORE.INFORMATION_SCHEMA.TABLES
    WHERE TABLE_SCHEMA = 'REGISTRY' AND TABLE_NAME = 'METADATA_RECENCY';

    IF (table_exists) THEN
        UPDATE CORE.REGISTRY.metadata_recency
        SET synced_through_ts = (
                SELECT COALESCE(MAX(effective_start_ts), '1970-01-01'::TIMESTAMP_NTZ)
                FROM {{ dimension_fqn }}
                WHERE is_current = TRUE
            ),
            last_synced_at = CURRENT_TIMESTAMP()
        WHERE dimension_name = '{{ dimension_name }}'
          AND consumer_model = '{{ consumer_model }}'
          {%- if processed_chains | length > 0 %}
          AND chain IN ({{ "'" ~ (processed_chains | join("', '")) ~ "'" }})
          {%- endif %};
    END IF;
END;
$$

{% endmacro %}
