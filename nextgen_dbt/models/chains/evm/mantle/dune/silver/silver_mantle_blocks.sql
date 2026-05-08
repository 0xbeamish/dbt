{{ config(
    enabled=false,
    group="mantle"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer has been eliminated for this model
-- ============================================================================
-- Gold references Bronze directly for efficiency.
-- See: documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md
-- ============================================================================

select null as deprecated
