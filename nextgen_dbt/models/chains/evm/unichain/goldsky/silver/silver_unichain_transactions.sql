{{ config(
    enabled=false,
    group="unichain"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer has been eliminated for this model
-- ============================================================================
-- Transactions skip Silver - Gold reads directly from Bronze.
-- Rationale: Silver provided minimal transformation value (only schema selection)
-- See: documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md
-- ============================================================================

select null as deprecated
