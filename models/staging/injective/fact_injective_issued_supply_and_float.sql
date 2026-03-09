{{
    config(
        materialized="incremental",
        snowflake_warehouse="INJECTIVE",
        unique_key="date",
    )
}}


WITH mints AS (
    SELECT
        Date,
        Mints
    FROM {{ ref("fact_injective_mints_silver") }}
),
outflows AS (
    SELECT
        Date,
        OUTFLOWS
    FROM {{ ref("fact_injective_unlocks") }}
),
revenue AS (
    SELECT
        Date,
        revenue_native
    FROM {{ ref("fact_injective_revenue_silver") }}
),
combined AS (
    SELECT
        COALESCE(m.date, o.date, r.date) AS date,
        COALESCE(m.mints, 0) AS mints,
        COALESCE(o.outflows, 0) AS outflows,
        COALESCE(r.revenue_native, 0) AS revenue_native
    FROM mints m
    FULL OUTER JOIN outflows o ON m.date = o.date
    FULL OUTER JOIN revenue r ON COALESCE(m.date, o.date) = r.date
    {% if is_incremental() %}
    WHERE COALESCE(m.date, o.date, r.date) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),
date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2020-10-20' AND date <= to_date(sysdate())
    {% if is_incremental() %}
    AND date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),
{% if is_incremental() %}
cumulative_base AS (
    SELECT
        COALESCE(cumulative_mints, 0) AS prev_cumulative_mints,
        COALESCE(cumulative_burns, 0) AS prev_cumulative_burns,
        COALESCE(circulating_supply, 0) AS prev_circulating_supply
    FROM {{ this }}
    WHERE date < (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    ORDER BY date DESC
    LIMIT 1
),
last_known_foundation AS (
    SELECT foundation_wallet_total AS last_foundation_balance
    FROM {{ this }}
    WHERE date < (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    ORDER BY date DESC
    LIMIT 1
),
{% endif %}
cumulative_supply AS (
    SELECT
        date,
        mints,
        outflows,
        revenue_native,
        {% if is_incremental() %}
        (SELECT prev_circulating_supply FROM cumulative_base)
            + SUM(mints + outflows - revenue_native) OVER (ORDER BY date)
            AS circulating_supply
        {% else %}
        SUM(mints + outflows - revenue_native) OVER (ORDER BY date) - 500002 AS circulating_supply
        {% endif %}
    FROM combined
    {% if is_incremental() %}
    WHERE date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

cumulative_mints AS (
    SELECT
        d.date,
        SUM(m.mints) OVER (ORDER BY d.date) AS cumulative_mints
    FROM date_spine d
    LEFT JOIN mints m on d.date = m.date
),

cumulative_burns AS (
    SELECT
        d.date,
        SUM(r.revenue_native) OVER (ORDER BY d.date) AS cumulative_burns
    FROM date_spine d
    LEFT JOIN revenue r on d.date = r.date
),
foundation_balance_raw AS (
    SELECT
        block_timestamp::date AS date,
        MAX(balance_token / 1e18) AS foundation_balance
    FROM {{ ref('fact_ethereum_address_balances_by_token') }}
    WHERE
        lower(address) = lower('0x7E233EAfC76243474369bd080238fD6EB36A73CE')
        AND lower(contract_address) = lower('0xe28b3B32B6c345A34Ff64674606124Dd5Aceca30')
        {% if is_incremental() %}
        AND block_timestamp::date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
    GROUP BY block_timestamp::date
),
foundation_balance_filled AS (
    SELECT
        d.date,
        COALESCE(
            LAST_VALUE(f.foundation_balance IGNORE NULLS) OVER (
                ORDER BY d.date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ),
            {% if is_incremental() %}
            (SELECT last_foundation_balance FROM last_known_foundation),
            {% endif %}
            0
        ) AS foundation_wallet_balance
    FROM date_spine d
    LEFT JOIN foundation_balance_raw f ON d.date = f.date
)
SELECT
    d.date,
    cs.revenue_native AS burned_inj,
    {% if is_incremental() %}
    (SELECT prev_cumulative_mints FROM cumulative_base) + COALESCE(cm.cumulative_mints, 0) AS cumulative_mints,
    (SELECT prev_cumulative_burns FROM cumulative_base) + COALESCE(cb.cumulative_burns, 0) AS cumulative_burns,
    100000000
        + ((SELECT prev_cumulative_mints FROM cumulative_base) + COALESCE(cm.cumulative_mints, 0))
        - ((SELECT prev_cumulative_burns FROM cumulative_base) + COALESCE(cb.cumulative_burns, 0))
        AS total_supply,
    COALESCE(fbf.foundation_wallet_balance, 0) AS foundation_wallet_total,
    GREATEST(COALESCE(fbf.foundation_wallet_balance, 0) - 44670000, 0) AS foundation_balance_actual,
    100000000
        + ((SELECT prev_cumulative_mints FROM cumulative_base) + COALESCE(cm.cumulative_mints, 0))
        - GREATEST(COALESCE(fbf.foundation_wallet_balance, 0) - 44670000, 0)
        - ((SELECT prev_cumulative_burns FROM cumulative_base) + COALESCE(cb.cumulative_burns, 0))
        AS issued_supply,
    {% else %}
    COALESCE(cm.cumulative_mints, 0) AS cumulative_mints,
    COALESCE(cb.cumulative_burns, 0) as cumulative_burns,
    100000000 + COALESCE(cm.cumulative_mints, 0) - COALESCE(cb.cumulative_burns, 0) AS total_supply,
    COALESCE(fbf.foundation_wallet_balance, 0) AS foundation_wallet_total,
    GREATEST(COALESCE(fbf.foundation_wallet_balance, 0) - 44670000, 0) AS foundation_balance_actual,
    100000000 + COALESCE(cm.cumulative_mints, 0)
        - GREATEST(COALESCE(fbf.foundation_wallet_balance, 0) - 44670000, 0)
        - COALESCE(cb.cumulative_burns, 0) AS issued_supply,
    {% endif %}
    LAST_VALUE(cs.circulating_supply IGNORE NULLS) OVER (
            ORDER BY d.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS circulating_supply
FROM date_spine d
LEFT JOIN cumulative_supply cs on d.date = cs.date
LEFT JOIN cumulative_mints cm ON d.date = cm.date
LEFT JOIN foundation_balance_filled fbf ON d.date = fbf.date
LEFT JOIN cumulative_burns cb on d.date = cb.date
ORDER BY d.date
