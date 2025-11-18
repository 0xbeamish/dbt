{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date"],
        snowflake_warehouse="BITTENSOR"
    )
}}

{% set backfill_date = var("backfill_date", None) %}
{% set finney_migration_date = "2023-03-20" %} -- this is when current bittensor chain launched
{% set dtao_launch = "2025-02-15" %} -- this is when dtao launched
{% set pre_dtao_total_recycles = 259742.635908 %} -- this is the cumulative sum of recycles as of the date dtao launched
{% set finney_migration_to_dtao_days = 699 %} -- this is how many days between finney migration and dtao launch
{% set prehistory_daily_allocation = pre_dtao_total_recycles / finney_migration_to_dtao_days %} --dividing the total recycles by the number of days between finney migration and dtao launch to extrapolate the daily recycles

WITH
    registration_recycles AS (
        SELECT
            date
            , total_recycled_tao
        FROM {{ ref("fact_bittensor_reg_recycles") }}
    )
    , tao_txns AS (
        SELECT
            date
            , txn_fee_recycled
        FROM {{ ref("fact_bittensor_tao_txns") }}
    )
    , date_spine AS (
        {{ custom_date_spine(ctes_list=['registration_recycles', 'tao_txns']) }}
    )
    -- daily_fees combines the registration and txn facts on the shared spine
    , daily_fees AS (
        SELECT
            date_spine.date
            , registration_recycles.total_recycled_tao
            , tao_txns.txn_fee_recycled
            , COALESCE(registration_recycles.total_recycled_tao, 0) AS total_recycled_tao_safe
            , COALESCE(tao_txns.txn_fee_recycled, 0) AS txn_fee_recycled_safe
            , COALESCE(registration_recycles.total_recycled_tao, 0)
                + COALESCE(tao_txns.txn_fee_recycled, 0) AS standard_total_recycled
            , COALESCE(registration_recycles.total_recycled_tao, 0)
                + COALESCE(tao_txns.txn_fee_recycled, 0) AS standard_total_recycled_safe
            , GREATEST(
                0,
                DATEDIFF('day', date_spine.date, to_date('{{ dtao_launch }}'))
            ) AS days_until_launch
        FROM date_spine
        LEFT JOIN registration_recycles
            USING (date)
        LEFT JOIN tao_txns
            USING (date)
    )
    -- synthetic_cumulative_totals builds the back-filled cumulative curve used for pre-dtAO history
    , synthetic_cumulative_totals AS (
        SELECT
            daily_fees.*
            , CASE
                WHEN daily_fees.date <= to_date('{{ dtao_launch }}') THEN
                    GREATEST(
                        {{ prehistory_daily_allocation }},
                        {{ pre_dtao_total_recycles }}
                            - daily_fees.days_until_launch * {{ prehistory_daily_allocation }}
                    )
                ELSE
                    {{ pre_dtao_total_recycles }}
                        + SUM(
                            CASE
                                WHEN daily_fees.date > to_date('{{ dtao_launch }}')
                                    THEN daily_fees.standard_total_recycled_safe
                                ELSE 0
                            END
                        ) OVER (
                            ORDER BY daily_fees.date
                            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
                        )
              END AS synthetic_cumulative
        FROM daily_fees
    )
    -- synthetic_cumulative_with_next lets us convert the cumulative series into daily increments
    , synthetic_cumulative_with_next AS (
        SELECT
            synthetic_cumulative_totals.*
            , LEAD(synthetic_cumulative) OVER (ORDER BY synthetic_cumulative_totals.date) AS next_cumulative
        FROM synthetic_cumulative_totals
    )

SELECT
    synthetic_cumulative_with_next.date
    , CASE
        WHEN synthetic_cumulative_with_next.date < to_date('{{ dtao_launch }}')
            THEN NULL
        WHEN synthetic_cumulative_with_next.date = to_date('{{ dtao_launch }}')
            THEN {{ prehistory_daily_allocation }}
        ELSE synthetic_cumulative_with_next.total_recycled_tao
      END AS registration_recycles_native
    , synthetic_cumulative_with_next.txn_fee_recycled AS txn_fee_native
    , CASE
        WHEN synthetic_cumulative_with_next.date >= to_date('{{ dtao_launch }}')
            THEN COALESCE(
                    CASE
                        WHEN synthetic_cumulative_with_next.date < to_date('{{ dtao_launch }}')
                            THEN NULL
                        WHEN synthetic_cumulative_with_next.date = to_date('{{ dtao_launch }}')
                            THEN {{ prehistory_daily_allocation }}
                        ELSE synthetic_cumulative_with_next.total_recycled_tao
                    END
                , 0)
                + COALESCE(synthetic_cumulative_with_next.txn_fee_recycled, 0)
        WHEN synthetic_cumulative_with_next.next_cumulative IS NULL
            THEN synthetic_cumulative_with_next.standard_total_recycled_safe
        ELSE GREATEST(
                synthetic_cumulative_with_next.next_cumulative - synthetic_cumulative_with_next.synthetic_cumulative
            , 0)
      END AS total_recycled_native
FROM synthetic_cumulative_with_next
WHERE true
    AND synthetic_cumulative_with_next.date < to_date(sysdate())
{% if backfill_date %}
    AND synthetic_cumulative_with_next.date >= to_date('{{ backfill_date }}')
{% elif is_incremental() %}
    AND synthetic_cumulative_with_next.date >= dateadd('day', -3, (SELECT max(date) FROM {{ this }}))
{% endif %}

