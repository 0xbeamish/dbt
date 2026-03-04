{{ config(
    enabled=false,
    group="linea"
) }}

-- ============================================================================
-- DEPRECATED: Separate receipts parquet no longer needed
-- ============================================================================
-- This model normalized raw_linea_receipts (hex-to-number conversions, address
-- lowercasing) and was joined with bronze_linea_transactions in Silver to
-- produce the full transaction schema.
--
-- Goldsky later updated the Linea transactions parquet to include receipt fields
-- inline (receipt_gas_used, receipt_effective_gas_price, receipt_status, etc.),
-- matching the standard pattern used by other chains (e.g., Ink).
--
-- Receipt conversions now happen directly in bronze_linea_transactions.
-- Silver transactions is also deprecated.
-- Stubbed in PR #3220.
-- ============================================================================

select null as deprecated
