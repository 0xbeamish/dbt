{{
    config(
        materialized="table",
        database="aerodrome",
        schema="core",
        snowflake_warehouse="AERODROME",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias="ez_metrics_by_category",
    )
}}

WITH aerodrome_data_raw AS (
    SELECT
        DATE
        , CASE
            WHEN
                (
                    (LOWER(token_a) IN ('eurc', 'veur') AND token_b ILIKE ('%usd%'))
                    OR
                    (token_a ILIKE ('%usd%') AND LOWER(token_b) IN ('eurc', 'veur'))
                )
            THEN 'EUR-USD'
            WHEN
                (
                    (LOWER(token_a) = 'mxne' AND token_b ILIKE ('%usd%'))
                    OR
                    (token_b ILIKE ('%usd%') AND LOWER(token_a) = 'mxne')
                )
            THEN 'MXN-USD'
            WHEN
                (
                    (LOWER(token_a) = 'cadc' AND token_b ILIKE ('%usd%'))
                    OR
                    (token_b ILIKE ('%usd%') AND LOWER(token_a) = 'cadc')
                )
            THEN 'CAD-USD'
            WHEN
                (
                    (LOWER(token_a) IN ('vchf', 'zchf') AND token_b ILIKE ('%usd%'))
                    OR
                    (token_a ILIKE ('%usd%') AND LOWER(token_b) IN ('vchf', 'zchf'))
                )
            THEN 'CHF-USD'
            WHEN
                (
                    (LOWER(token_a) = 'vgbp' AND token_b ILIKE ('%usd%'))
                    OR
                    (token_b ILIKE ('%usd%') AND LOWER(token_a) = 'vgbp')
                )
            THEN 'GBP-USD'
        END AS category
        , SUM(volume_usd) AS spot_volume
    FROM {{ ref('fact_aerodrome_swap_volume_per_pair')}}
    GROUP BY 1, 2
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['aerodrome_data_raw'], column_name='category') }}
)

SELECT
    date_spine.date
    , date_spine.category
    , aerodrome_data_raw.spot_volume
FROM date_spine
LEFT JOIN aerodrome_data_raw USING (date, category)

ORDER BY 1