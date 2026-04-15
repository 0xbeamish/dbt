{{ config(
    enabled=false,
    group="provenance"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer has been eliminated for this model
-- ============================================================================
-- As of 2026-03, this model is disabled. Gold reads directly from Bronze.
--
-- Rationale:
-- - Cosmos transactions are message containers with no from/to addresses
-- - No enrichment JOIN needed (unlike Goldsky EVM events)
-- - Gold now references Bronze directly, reducing pipeline complexity
-- ============================================================================

select null as deprecated
