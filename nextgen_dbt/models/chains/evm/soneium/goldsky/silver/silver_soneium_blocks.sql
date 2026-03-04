{{ config(
    enabled=false,
    group="soneium"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer has been eliminated for this model
-- ============================================================================
-- Blocks skip Silver - Gold reads directly from Bronze.
-- Rationale: Silver provided minimal transformation value (only schema selection)
-- ============================================================================

select null as deprecated
