{% macro update_evm_chain_event_registry() %}
{#-
    Post-hook macro to incrementally update the chain-event registry after decoded_events completes.

    Called as post-hook on fact_evm_decoded_events to guarantee correct ordering:
    1. decoded_events processes new/changed rows (all get same processed_at = current_timestamp)
    2. This post-hook updates registry with newly processed chain+event combinations

    UPDATE STRATEGY (two mechanisms work together):
      1. Post-hook (this macro): Fast incremental updates after each decoded_events run.
         Uses additive logic for occurrence_count (efficient but may drift after full refresh).
      2. Model rebuild (int_evm_chain_event_registry): Periodic full refresh resets all values
         to ground truth. Run with:
         dbt run -s int_evm_chain_event_registry --vars '{"allow_full_refresh_registries": true}'

    MAINTENANCE: Schedule periodic model rebuilds (weekly/monthly) if accurate occurrence_count
    matters. This post-hook handles day-to-day updates; the model rebuild corrects any drift.

    Incremental filter uses processed_at because:
    - processed_at = when row was decoded (set by decoded_events)
    - All rows in a single run share the same processed_at timestamp
    - Global max(last_processed_at) represents "last processing run"
    - Captures exactly what's been DECODED since last registry update

    Uses MERGE to:
    - INSERT new chain+event combinations
    - UPDATE existing combinations (last_seen_at, last_processed_at)
    - PRESERVE first_seen_at (not updated on match)

    Note on occurrence_count: Uses additive logic (target + source) which is efficient but
    will inflate counts if decoded_events is fully refreshed. This is acceptable because:
    - occurrence_count is informational only (not used for runtime classification)
    - Periodic model rebuild resets counts to accurate values

    If registry table doesn't exist, skips update (allows decoded_events to run before registry is initialized)
    To initialize registry: dbt run -s int_evm_chain_event_registry
-#}

EXECUTE IMMEDIATE $$
DECLARE
    table_exists BOOLEAN;
BEGIN
    -- Check if registry table exists
    SELECT COUNT(*) > 0 INTO table_exists
    FROM CORE.INFORMATION_SCHEMA.TABLES
    WHERE TABLE_SCHEMA = 'REGISTRIES' AND TABLE_NAME = 'EVM_CHAIN_EVENT_REGISTRY';

    IF (table_exists) THEN
        MERGE INTO CORE.REGISTRIES.evm_chain_event_registry AS target
        USING (
            SELECT
                artemis_chain_id,
                chain,
                topic_0,
                indexed_topic_count,
                MIN(block_date) AS first_seen_at,
                MAX(block_date) AS last_seen_at,
                COUNT(*) AS occurrence_count,
                MAX(processed_at) AS last_processed_at
            FROM CORE.EVM.decoded_events
            WHERE processed_at > (
                SELECT COALESCE(MAX(last_processed_at), '1900-01-01'::TIMESTAMP)
                FROM CORE.REGISTRIES.evm_chain_event_registry
            )
            GROUP BY 1, 2, 3, 4
        ) AS source
        ON target.artemis_chain_id = source.artemis_chain_id
           AND target.topic_0 = source.topic_0
           AND target.indexed_topic_count = source.indexed_topic_count
        WHEN MATCHED THEN UPDATE SET
            chain = source.chain,
            last_seen_at = GREATEST(target.last_seen_at, source.last_seen_at),
            occurrence_count = target.occurrence_count + source.occurrence_count,
            last_processed_at = source.last_processed_at
        WHEN NOT MATCHED THEN INSERT (
            artemis_chain_id, chain, topic_0, indexed_topic_count,
            first_seen_at, last_seen_at, occurrence_count, last_processed_at
        ) VALUES (
            source.artemis_chain_id, source.chain, source.topic_0, source.indexed_topic_count,
            source.first_seen_at, source.last_seen_at, source.occurrence_count, source.last_processed_at
        );
    END IF;
END;
$$

{% endmacro %}
