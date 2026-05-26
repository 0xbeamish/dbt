{{
    config(
        meta={"share_view_name": "fact_kalshi_trades"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized="incremental",
        snowflake_warehouse="KALSHI",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        unique_key="trade_id",
        incremental_strategy="merge",
    )
}}

WITH seed_overrides AS (
    SELECT
        ticker_prefix,
        category AS override_category,
        sub_category,
        default_market_question
    FROM {{ ref('kalshi_series_ticker_category_overrides') }}
),
parent_metadata AS (
    SELECT
        _dlt_id,
        event_ticker,
        event_title,
        event_subtitle,
        category
    FROM {{ source("DLT_LANDING", "kalshi_market_metadata") }}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY event_ticker ORDER BY _dlt_load_id DESC) = 1
),
submarkets AS (
    SELECT DISTINCT
        km.ticker,
        km.yes_subtitle,
        km.result,
        km._dlt_parent_id
    FROM {{ source("DLT_LANDING", "kalshi_market_metadata__markets") }} km
    INNER JOIN parent_metadata pm
        ON km._dlt_parent_id = pm._dlt_id
),
trades_old AS (
    SELECT
        f.value:ticker_name::STRING    AS ticker_name,
        f.value:report_ticker::STRING  AS report_ticker,
        f.value:date::STRING           AS trade_date,
        f.value:create_ts::STRING      AS create_ts,
        f.value:contracts_traded::NUMBER AS contracts_traded,
        f.value:price::NUMBER          AS price
    FROM {{ source("PROD_LANDING", "raw_kalshi_trade_data") }} t,
         LATERAL FLATTEN(input => t.JSON_RAW) f
    WHERE t.JSON_RAW:date IS NULL
),
trades_new AS (
    SELECT
        t.JSON_RAW:ticker_name::STRING    AS ticker_name,
        t.JSON_RAW:report_ticker::STRING  AS report_ticker,
        t.JSON_RAW:date::STRING           AS trade_date,
        t.JSON_RAW:create_ts::STRING      AS create_ts,
        t.JSON_RAW:contracts_traded::NUMBER AS contracts_traded,
        t.JSON_RAW:price::NUMBER          AS price
    FROM {{ source("PROD_LANDING", "raw_kalshi_trade_data") }} t
    WHERE t.JSON_RAW:date::VARCHAR IS NOT NULL
),
all_trades AS (
    SELECT * FROM trades_old
    UNION ALL
    SELECT * FROM trades_new
),
enriched_trades AS (
    SELECT
        at.ticker_name,
        at.report_ticker,
        at.trade_date,
        at.create_ts,
        at.contracts_traded,
        at.price,
        sm.yes_subtitle,
        sm.result,
        pm.event_title,
        pm.event_subtitle,
        pm.category,
        s.override_category,
        s.sub_category,
        s.default_market_question
    FROM all_trades at
    LEFT JOIN submarkets sm
        ON at.ticker_name = sm.ticker
    LEFT JOIN parent_metadata pm
        ON sm._dlt_parent_id = pm._dlt_id
    LEFT JOIN seed_overrides s
        ON at.report_ticker LIKE s.ticker_prefix || '%'
    {% if is_incremental() %}
    WHERE TRY_TO_TIMESTAMP_TZ(at.create_ts)::TIMESTAMP_NTZ > (SELECT MAX(trade_timestamp) FROM {{ this }})
    {% endif %}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY at.ticker_name, at.create_ts, at.contracts_traded, at.price
        ORDER BY LENGTH(s.ticker_prefix) DESC NULLS LAST
    ) = 1
)
SELECT
    MD5(
        COALESCE(ticker_name, '') || '|' ||
        COALESCE(create_ts, '') || '|' ||
        COALESCE(contracts_traded::VARCHAR, '') || '|' ||
        COALESCE(price::VARCHAR, '')
    )::VARCHAR AS trade_id,
    TRY_TO_TIMESTAMP_TZ(create_ts)::TIMESTAMP_NTZ AS trade_timestamp,
    'kalshi' AS platform,
    ticker_name::VARCHAR AS market_id,
    event_title::VARCHAR AS market_question,
    event_subtitle::VARCHAR AS market_description,
    COALESCE(
        NULLIF(TRIM(category), ''),
        override_category,
        'Other'
    )::VARCHAR AS category,
    yes_subtitle::VARCHAR AS outcome,
    NULL::VARCHAR AS side,
    price / 100.0 AS price,
    contracts_traded::FLOAT AS num_contracts,
    contracts_traded::FLOAT AS volume,
    NULL::FLOAT AS fee_usd,
    NULL::VARCHAR AS tx_hash,
    NULL::VARCHAR AS maker_address,
    NULL::VARCHAR AS taker_address,
    ticker_name::VARCHAR AS market_slug,
    NULL::ARRAY AS tags,
    CASE result
        WHEN 'yes' THEN TRUE
        WHEN 'no' THEN FALSE
        ELSE NULL
    END AS winner
FROM enriched_trades
