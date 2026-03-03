{{ config(
    enabled=false,
    group="linea"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer has been eliminated for this model
-- ============================================================================
-- Transactions skip Silver - Gold reads directly from Bronze.
-- Receipt data now inline in transactions parquet (RAW/Bronze).
-- ============================================================================

select null as deprecated
