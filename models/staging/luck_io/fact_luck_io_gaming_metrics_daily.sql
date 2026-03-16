{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="day",
        snowflake_warehouse="LUCK_IO",
    )
}}

WITH player_addrs AS (
    SELECT
        'yYWjk6ycNwCPYAjqykJYYDK12geW9JBRi3RqZHu4Rmt' AS casino_treasury
        , 'E1f2ZX387tP8MJweeVRqhrShs8Ge8hpZnJeNGEFKQ7kN' AS upgrade_authority
        , '4pjbtQCpaXFrmT7wcfuCQnAWLCUhRuK9CKQyvou1F5xo' AS casino_program
)

, raw_prices AS (
    SELECT
        hour::date AS day
        , token_address AS mint
        , AVG(price) AS price_usd
    FROM {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    WHERE
        blockchain = 'solana'
        {% if is_incremental() %}
            AND hour
            >= (SELECT DATEADD('day', -3, MAX(t."DAY")) FROM {{ this }} AS t)
        {% endif %}
    GROUP BY 1, 2
)

, base AS (
    SELECT
        f.block_timestamp::date AS day
        , f.tx_from
        , f.tx_to
        , f.mint
        , f.amount
    FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} AS f
    , player_addrs AS a
    WHERE
        (f.tx_from = a.casino_treasury OR f.tx_to = a.casino_treasury)
        {% if is_incremental() %}
            AND f.block_timestamp
            >= (SELECT DATEADD('day', -3, MAX(t."DAY")) FROM {{ this }} AS t)
        {% endif %}
)

, valued AS (
    SELECT
        b.day
        , b.tx_from
        , b.tx_to
        , b.mint
        , b.amount * COALESCE(p.price_usd, 0) AS amount_usd
    FROM base AS b
    LEFT JOIN raw_prices AS p
        ON b.day = p.day AND b.mint = p.mint
)

, labeled AS (
    SELECT
        v.day
        , v.amount_usd
        , CASE
            WHEN
                v.tx_to = a.casino_treasury AND v.tx_from <> a.casino_treasury
                THEN v.tx_from
            WHEN
                v.tx_from = a.casino_treasury AND v.tx_to <> a.casino_treasury
                THEN v.tx_to
        END AS user_address
        , CASE
            WHEN v.tx_to = a.casino_treasury THEN 'player_loss'
            WHEN v.tx_from = a.casino_treasury THEN 'player_win'
        END AS side
    FROM valued AS v
    INNER JOIN player_addrs AS a ON 1 = 1
)

, filtered AS (
    SELECT
        day
        , user_address
        , side
        , amount_usd
    FROM labeled, player_addrs AS a
    WHERE
        user_address IS NOT NULL
        AND user_address NOT IN (
            a.upgrade_authority, a.casino_program, a.casino_treasury
        )
        AND user_address NOT LIKE 'proov%'
        AND user_address NOT LIKE '1111%'
)

, user_day AS (
    SELECT
        day
        , user_address
        , SUM(CASE WHEN side = 'player_loss' THEN amount_usd ELSE 0 END)
            AS losses_usd
        , SUM(CASE WHEN side = 'player_win' THEN amount_usd ELSE 0 END)
            AS wins_usd
    FROM filtered
    GROUP BY 1, 2
)

SELECT
    day
    , SUM(losses_usd) AS losses_usd
    , SUM(wins_usd) AS wins_usd
    , SUM(losses_usd + wins_usd) AS volume_usd
    , SUM(losses_usd - wins_usd) AS casino_margin_usd
    , COUNT(
        DISTINCT CASE WHEN (losses_usd + wins_usd) > 0 THEN user_address END
    ) AS active_players
    , COUNT(
        DISTINCT CASE WHEN (wins_usd - losses_usd) > 0 THEN user_address END
    ) AS winners
    , COUNT(
        DISTINCT CASE WHEN (wins_usd - losses_usd) < 0 THEN user_address END
    ) AS losers
FROM user_day
GROUP BY 1
