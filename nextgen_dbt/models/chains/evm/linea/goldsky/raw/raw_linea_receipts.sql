{{ config(
    enabled=false,
    group="linea"
) }}

-- ============================================================================
-- DEPRECATED: Separate receipts parquet no longer needed
-- ============================================================================
-- Goldsky originally delivered Linea receipt data (gas_used, effective_gas_price,
-- contract_address, receipt_status, cumulative_gas_used) in a separate receipts
-- parquet. This required a Silver JOIN (silver_linea_transactions) to enrich
-- transactions with receipt fields.
--
-- Goldsky later updated the Linea transactions parquet to include receipt fields
-- inline (receipt_gas_used, receipt_effective_gas_price, receipt_status, etc.),
-- matching the standard pattern used by other chains (e.g., Ink).
--
-- Receipt fields are now extracted in raw_linea_transactions and converted in
-- bronze_linea_transactions. Silver transactions is also deprecated.
-- Stubbed in PR #3220.
-- ============================================================================

select null as deprecated
