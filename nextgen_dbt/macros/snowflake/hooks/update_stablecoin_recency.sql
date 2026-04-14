{% macro update_stablecoin_recency(consumer_model) %}
{#-
    Post-hook macro to update stablecoin metadata recency after a consuming model completes.

    Sets synced_through_ts to the current max(effective_start_ts) from the stablecoin dim.
    This ensures the next run can detect any stablecoin entries added after this point.

    Simpler than update_metadata_recency — no chain-level tracking (Solana only),
    no event detection gate (always advances).

    If the recency table doesn't exist yet, skips the update silently.
    To initialize: dbt run -s int_metadata_recency

    Args:
        consumer_model: Downstream model that consumed it (e.g., 'solana_token_transfers')

    NOTE: Uses hardcoded FQNs because post-hooks execute as raw SQL in
    EXECUTE IMMEDIATE blocks where {{ ref() }} does not resolve.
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
                FROM GOLD.SVM_METADATA.dim_svm_stablecoin_contracts
                WHERE is_current = TRUE
            ),
            last_synced_at = CURRENT_TIMESTAMP()
        WHERE dimension_name = 'stablecoin_contracts'
          AND consumer_model = '{{ consumer_model }}';
    END IF;
END;
$$

{% endmacro %}
