{{ config(
    materialized='incremental',
    unique_key='week_start',
    incremental_strategy='merge',
    cluster_by=['week_start'],
    tags=['product_analytics'],
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}

-- ───────────── BASE TABLE ─────────────
WITH base AS (
    SELECT
        DISTINCT_ID,
        week_start,
        URL_PATH,
        GEO_COUNTRY,
        REFERRING_DOMAIN,
        FULL_URL,
        DEVICE_TYPE,
        EVENT_TS,
        SESSION_ID,
        IS_AUTOCAPTURE,
        IS_PAGEVIEW
    FROM
        {{ ref('fact_terminal_events') }}
    WHERE
        IS_PAGEVIEW
        {% if is_incremental() %}
        AND week_start >= (
            SELECT COALESCE(MAX(week_start), '1970-01-01'::DATE)
            FROM {{ this }}
        )
        {% endif %}
),
-- ───────────── WEEKLY ACTIVE USERS ─────────────
weekly_active_users AS (
    SELECT
        week_start,
        COUNT(DISTINCT DISTINCT_ID) AS weekly_active_users
    FROM
        base
    GROUP BY
        week_start
),
-- ───────────── RETENTION COHORTS ─────────────
first_seen AS (
    SELECT
        DISTINCT_ID,
        MIN(week_start) AS first_week
    FROM
        base
    WHERE
        week_start BETWEEN CURRENT_DATE - INTERVAL '60 days'
        AND CURRENT_DATE - INTERVAL '30 days'
    GROUP BY
        DISTINCT_ID
),
retention_raw AS (
    SELECT
        f.DISTINCT_ID,
        f.first_week,
        b.week_start AS returning_week
    FROM
        first_seen f
        JOIN base b ON f.DISTINCT_ID = b.DISTINCT_ID
    WHERE
        b.week_start >= f.first_week
),
week_buckets AS (
    SELECT
        first_week,
        DATEDIFF(week, first_week, returning_week) AS week_number,
        DISTINCT_ID
    FROM
        retention_raw
    WHERE
        DATEDIFF(week, first_week, returning_week) <= 4
),
weekly_retention AS (
    SELECT
        first_week AS cohort_start,
        OBJECT_CONSTRUCT(
            'week_0',
            COUNT(
                DISTINCT CASE
                    WHEN week_number = 0 THEN DISTINCT_ID
                END
            ),
            'week_1',
            COUNT(
                DISTINCT CASE
                    WHEN week_number = 1 THEN DISTINCT_ID
                END
            ),
            'week_2',
            COUNT(
                DISTINCT CASE
                    WHEN week_number = 2 THEN DISTINCT_ID
                END
            ),
            'week_3',
            COUNT(
                DISTINCT CASE
                    WHEN week_number = 3 THEN DISTINCT_ID
                END
            ),
            'week_4',
            COUNT(
                DISTINCT CASE
                    WHEN week_number = 4 THEN DISTINCT_ID
                END
            )
        ) AS retention_cohorts
    FROM
        week_buckets
    GROUP BY
        first_week
),
-- ───────────── GROWTH ACCOUNTING ─────────────
user_weeks AS (
    SELECT
        DISTINCT_ID,
        week_start
    FROM
        base
),
labeled AS (
    SELECT
        DISTINCT_ID,
        week_start,
        CASE
            WHEN prev_week IS NULL THEN 'new'
            WHEN DATEDIFF(week, prev_week, week_start) = 1 THEN 'returning'
            ELSE 'resurrecting'
        END AS status
    FROM
        (
            SELECT
                DISTINCT_ID,
                week_start,
                LAG(week_start) OVER (
                    PARTITION BY DISTINCT_ID
                    ORDER BY
                        week_start
                ) AS prev_week
            FROM
                user_weeks
        )
),
dormant AS (
    SELECT
        DISTINCT_ID,
        DATEADD(week, 1, week_start) AS week_start,
        'dormant' AS status
    FROM
        (
            SELECT
                DISTINCT_ID,
                week_start,
                LEAD(week_start) OVER (
                    PARTITION BY DISTINCT_ID
                    ORDER BY
                        week_start
                ) AS next_week
            FROM
                user_weeks
        )
    WHERE
        next_week IS NULL
        OR next_week > DATEADD(week, 1, week_start)
),
growth_status AS (
    SELECT
        week_start,
        status,
        COUNT(DISTINCT DISTINCT_ID) AS user_count
    FROM
        (
            SELECT
                *
            FROM
                labeled
            UNION ALL
            SELECT
                *
            FROM
                dormant
        )
    GROUP BY
        week_start,
        status
),
growth_json AS (
    SELECT
        week_start,
        OBJECT_AGG(status, user_count) AS growth_accounting
    FROM
        growth_status
    GROUP BY
        week_start
),
-- ───────────── PATH DICTIONARY (FIXED) ─────────────
path_dict AS (
    SELECT
        week_start,
        OBJECT_AGG(path_category, total_views) AS pageviews_by_path
    FROM
        (
            SELECT
                week_start,
                CASE
                    WHEN URL_PATH = '/home' THEN 'Home'
                    WHEN URL_PATH = '/chains' THEN 'Chains'
                    WHEN URL_PATH = '/sectors' THEN 'Sectors'
                    WHEN URL_PATH = '/stablecoins' THEN 'Stablecoins'
                    WHEN URL_PATH = '/directory' THEN 'Directory'
                    WHEN URL_PATH = '/developer-activity' THEN 'Dev Activity'
                    WHEN URL_PATH = '/application-activity' THEN 'Application Activity'
                    WHEN URL_PATH = '/dashboard-builder' THEN 'Dashboard Builder'
                    WHEN URL_PATH = '/chart-builder' THEN 'Chart Builder'
                    WHEN URL_PATH IN ('/assets') THEN 'Assets'
                    WHEN URL_PATH = '/flows' THEN 'Flows'
                    WHEN URL_PATH = '/digital-asset-treasuries' THEN 'Digitial Asset Treasuries'
                    ELSE 'Other'
                END AS path_category,
                COUNT(*) AS total_views
            FROM
                {{ ref('fact_terminal_events') }}
            WHERE
                IS_PAGEVIEW
                {% if is_incremental() %}
                AND week_start >= (SELECT MAX(week_start) FROM {{ this }})
                {% endif %}
            GROUP BY
                week_start,
                path_category
        )
    GROUP BY
        week_start
),
-- ───────────── COUNTRY DICTIONARY ─────────────
country_dict AS (
    SELECT
        week_start,
        OBJECT_AGG(GEO_COUNTRY, pageviews) AS country_pageviews
    FROM
        (
            SELECT
                week_start,
                GEO_COUNTRY,
                COUNT(*) AS pageviews
            FROM
                base
            GROUP BY
                week_start,
                GEO_COUNTRY
        )
    GROUP BY
        week_start
),
-- ───────────── REFERRING DOMAIN DICTIONARY ─────────────
referrer_dict AS (
    SELECT
        week_start,
        OBJECT_AGG(REFERRING_DOMAIN, pageviews) AS referring_domains
    FROM
        (
            SELECT
                week_start,
                REFERRING_DOMAIN,
                COUNT(*) AS pageviews
            FROM
                base
            WHERE
                REFERRING_DOMAIN IS NOT NULL
            GROUP BY
                week_start,
                REFERRING_DOMAIN
        )
    GROUP BY
        week_start
),
-- ───────────── PROTOCOL DICTIONARY ─────────────
protocol_dict AS (
    SELECT
        week_start,
        OBJECT_AGG(protocol_slug, unique_viewers) AS top_protocols
    FROM
        (
            SELECT
                week_start,
                LOWER(SPLIT_PART(SPLIT_PART(FULL_URL, '?', 1), '/', 5)) AS protocol_slug,
                COUNT(DISTINCT DISTINCT_ID) AS unique_viewers
            FROM
                base
            WHERE
                FULL_URL ILIKE '%/asset/%'
            GROUP BY
                week_start,
                protocol_slug
            HAVING
                protocol_slug IS NOT NULL
                AND protocol_slug <> ''
        )
    GROUP BY
        week_start
),
-- ───────────── DEVICE TYPE DICTIONARY ─────────────
device_dict AS (
    SELECT
        week_start,
        OBJECT_AGG(device_type, pageviews) AS pageviews_by_device
    FROM
        (
            SELECT
                week_start,
                DEVICE_TYPE,
                COUNT(*) AS pageviews
            FROM
                base
            WHERE
                IS_PAGEVIEW
                AND DEVICE_TYPE IS NOT NULL
                {% if is_incremental() %}
                AND week_start >= (SELECT MAX(week_start) FROM {{ this }})
                {% endif %}
            GROUP BY
                week_start,
                DEVICE_TYPE QUALIFY ROW_NUMBER() OVER (
                    PARTITION BY week_start
                    ORDER BY
                        COUNT(*) DESC
                ) <= 10
        )
    GROUP BY
        week_start
),
-- ───────────── RETENTION HEATMAP DICTIONARY ─────────────
retention_heatmap AS (
    SELECT
        cohort_start AS week_start,
        retention_cohorts AS retention_heatmap
    FROM
        weekly_retention
),
-- ───────────── FINAL SELECT ─────────────
final AS (
    SELECT
        p.week_start,
        w.weekly_active_users AS WAU,
        g.growth_accounting,
        rh.retention_heatmap,
        p.pageviews_by_path,
        c.country_pageviews,
        r.referring_domains,
        t.top_protocols,
        d.pageviews_by_device
    FROM
        path_dict p
        LEFT JOIN weekly_active_users w ON p.week_start = w.week_start
        LEFT JOIN growth_json g ON p.week_start = g.week_start
        LEFT JOIN retention_heatmap rh ON p.week_start = rh.week_start
        LEFT JOIN country_dict c ON p.week_start = c.week_start
        LEFT JOIN referrer_dict r ON p.week_start = r.week_start
        LEFT JOIN protocol_dict t ON p.week_start = t.week_start
        LEFT JOIN device_dict d ON p.week_start = d.week_start
    ORDER BY
        p.week_start
)
SELECT
    *
FROM
    final
ORDER BY
    week_start
