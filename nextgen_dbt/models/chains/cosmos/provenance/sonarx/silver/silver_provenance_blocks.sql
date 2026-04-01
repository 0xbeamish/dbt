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
-- - Silver provided minimal transformation value (pass-through from Bronze)
-- - Gold now references Bronze directly, reducing pipeline complexity
-- ============================================================================

select null as deprecated
