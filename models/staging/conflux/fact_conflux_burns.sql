{{
    config(
        materialized="table",
        snowflake_warehouse="CONFLUX",
    )
}}


WITH ranked AS (
  SELECT
    *,
    ROW_NUMBER() OVER (
      PARTITION BY CAST(EXTRACTION_DATE AS DATE)
      ORDER BY EXTRACTION_DATE DESC
    ) AS rn
  FROM {{ source("PROD_LANDING", "raw_conflux_burned_fee") }}
)
SELECT
  CAST(EXTRACTION_DATE AS DATE)                                   AS date,
  SOURCE_JSON:"burntStorageFeeDrip"::NUMBER                        AS burnt_storage_fee_drip,
  SOURCE_JSON:"burntGasFeeDrip"::NUMBER                            AS burnt_gas_fee_drip,
  SOURCE_JSON:"burntStorageFeeTotalDrip"::NUMBER                   AS burnt_storage_fee_total_drip,
  SOURCE_JSON:"burntGasFeeTotalDrip"::NUMBER                       AS burnt_gas_fee_total_drip,
  COALESCE(SOURCE_JSON:"burntStorageFeeCfx"::FLOAT,
           SOURCE_JSON:"burntStorageFeeDrip"::NUMBER / 1e18)       AS burnt_storage_fee_cfx,
  COALESCE(SOURCE_JSON:"burntGasFeeCfx"::FLOAT,
           SOURCE_JSON:"burntGasFeeDrip"::NUMBER / 1e18)           AS burnt_gas_fee_cfx,
  COALESCE(SOURCE_JSON:"burntStorageFeeTotalCfx"::FLOAT,
           SOURCE_JSON:"burntStorageFeeTotalDrip"::NUMBER / 1e18)  AS burnt_storage_fee_total_cfx,
  COALESCE(SOURCE_JSON:"burntGasFeeTotalCfx"::FLOAT,
           SOURCE_JSON:"burntGasFeeTotalDrip"::NUMBER / 1e18)      AS burnt_gas_fee_total_cfx
FROM ranked
WHERE rn = 1
ORDER BY date