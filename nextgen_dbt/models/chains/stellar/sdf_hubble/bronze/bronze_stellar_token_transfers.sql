{{ config(
    enabled=false,
    group="stellar"
) }}

-- ============================================================================
-- DEPRECATED: medallion lives in bigquery_us/, not nextgen_dbt/
-- ============================================================================
-- Stellar's RAW → BRONZE → GOLD medallion runs in BigQuery (closer to SDF
-- Hubble, partition-pruned, no SF compute on raw event data). See:
--   bigquery_us/models/chains/stellar/sdf_hubble/bronze/bronze_stellar_token_transfers.sql
--
-- Gold tables replicate to Snowflake via Iceberg federation:
--   bigquery_us/models/staging/stellar/gold_stellar_token_transfers_iceberg.sql  (producer)
--   models/staging/stellar/nextgen_gold/gold_stellar_token_transfers.sql         (consumer)
--
-- The nextgen Gold view (sibling sdf_hubble/gold/gold_stellar_token_transfers.sql)
-- selects from the SF-side consumer above. This stub preserves the standard
-- nextgen chain layout — raw/bronze/silver/gold — even though only the
-- gold layer is materially populated for Stellar.
--
-- Avoiding Snowflake-side RAW/BRONZE/SILVER for Stellar saves ~300+ GB/day
-- of Bronze replication (see PR #4498 cost discipline section).
-- ============================================================================

select null as deprecated
