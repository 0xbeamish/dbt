{{ config(
    enabled=false,
    group="linea"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer has been eliminated for this model
-- ============================================================================
-- Transactions skip Silver - Gold reads directly from Bronze.
-- Receipt data now inline in transactions parquet (RAW/Bronze).
-- Stubbed in PR #3220.
-- ============================================================================

select null as deprecated
