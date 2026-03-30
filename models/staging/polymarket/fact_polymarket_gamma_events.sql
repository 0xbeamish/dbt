{{ config(materialized="table", snowflake_warehouse="POLYMARKET") }}

WITH raw AS (
    SELECT
        id AS event_id,
        slug,
        title AS event_title,
        description AS event_description,
        NULLIF(TRIM(category), '') AS raw_category,
        volume,
        open_interest,
        liquidity,
        active,
        closed,
        archived,
        featured AS is_trending,
        TRY_PARSE_JSON(tags) AS tags,
        TRY_PARSE_JSON(series) AS series,
        TRY_PARSE_JSON(markets) AS markets,
        TO_TIMESTAMP_NTZ(extraction_timestamp, 'MM/DD/YYYY HH24:MI:SS') AS extraction_timestamp
    FROM {{ source("PROD_LANDING", "raw_polymarket_gamma_events") }}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY TO_TIMESTAMP_NTZ(extraction_timestamp, 'MM/DD/YYYY HH24:MI:SS') DESC) = 1
),

with_tag_labels AS (
    SELECT
        r.*,
        LOWER(ARRAY_TO_STRING(
            ARRAY_AGG(t.value:label::VARCHAR) WITHIN GROUP (ORDER BY t.index),
            ','
        )) AS tag_labels
    FROM raw r,
        LATERAL FLATTEN(input => r.tags, outer => true) t
    GROUP BY ALL
)

SELECT
    event_id,
    slug,
    event_title,
    event_description,
    COALESCE(
        raw_category,
        CASE
            WHEN tag_labels ILIKE ANY ('%sport%','%nba%','%nfl%','%soccer%','%tennis%','%baseball%','%hockey%','%golf%','%mma%','%boxing%','%olympics%','%cricket%','%f1%','%racing%','%ufc%','%fifa%','%epl%','%mlb%','%nhl%','%basketball%','%football%','%ncaa%','%poker%','%chess%','%wbb%')
                THEN 'Sports'
            WHEN tag_labels ILIKE ANY ('%politic%','%election%','%geopolitic%','%congress%','%senate%','%president%','%trump%','%biden%','%democrat%','%republican%','%vote%','%governor%','%legislat%','%parliament%')
                THEN 'Politics'
            WHEN tag_labels ILIKE ANY ('%crypto%','%bitcoin%','%ethereum%','%nft%','%defi%','%blockchain%','%token%','%solana%','%btc%','%eth%','%airdrop%','%memecoin%')
                THEN 'Crypto'
            WHEN tag_labels ILIKE ANY ('%finance%','%business%','%stock%','%economy%','%fed %','%ipo%','%interest rate%','%inflation%','%gdp%','%recession%','%earnings%')
                THEN 'Financials'
            WHEN tag_labels ILIKE ANY ('%science%','%space%','%tech%','%ai %','%artificial intelligence%','%robot%','%quantum%')
                THEN 'Science and Technology'
            WHEN tag_labels ILIKE ANY ('%pop-culture%','%entertainment%','%music%','%movie%','%tv%','%celebrit%','%art%','%oscar%','%grammy%','%youtube%','%mrbeast%','%tiktok%','%streamer%','%internet%')
                THEN 'Entertainment'
            WHEN tag_labels ILIKE ANY ('%world%','%ukraine%','%china%','%russia%','%war%','%military%','%israel%','%gaza%','%europe%','%eu %','%nato%','%middle east%')
                THEN 'World'
            WHEN tag_labels ILIKE ANY ('%coronavirus%','%covid%','%health%','%weather%','%climate%','%pandemic%','%vaccine%')
                THEN 'Climate and Weather'
        END,
        CASE
            WHEN LOWER(event_title) ILIKE ANY ('%nba%','%nfl%','%soccer%','%tennis%','%baseball%','%hockey%','%golf%','%mma%','%boxing%','%olympics%','%cricket%','%f1%','%ufc%','%super bowl%','%world cup%','%premier league%','%score%','%win by%','%points%','%game%','%match%','%championship%')
                THEN 'Sports'
            WHEN LOWER(event_title) ILIKE ANY ('%president%','%election%','%congress%','%senate%','%governor%','%vote%','%trump%','%biden%','%democrat%','%republican%','%inaugurate%','%impeach%','%political%','%primary%','%nominee%')
                THEN 'Politics'
            WHEN LOWER(event_title) ILIKE ANY ('%bitcoin%','%ethereum%','%crypto%','%btc%','%eth%','%solana%','%airdrop%','%token%','%defi%','%nft%','%blockchain%','%binance%','%coinbase%')
                THEN 'Crypto'
            WHEN LOWER(event_title) ILIKE ANY ('%stock%','%s&p%','%nasdaq%','%fed %','%interest rate%','%inflation%','%gdp%','%recession%','%earnings%','%ipo%','%dow jones%')
                THEN 'Financials'
            WHEN LOWER(event_title) ILIKE ANY ('%covid%','%vaccine%','%pandemic%','%coronavirus%','%cases%','%omicron%','%variant%')
                THEN 'Climate and Weather'
            WHEN LOWER(event_title) ILIKE ANY ('%erdogan%','%turkey%','%ukraine%','%russia%','%china%','%war%','%ceasefire%','%zelenskyy%','%romania%','%nato%')
                THEN 'World'
            WHEN LOWER(event_title) ILIKE ANY ('%oscar%','%grammy%','%youtube%','%mrbeast%','%views%','%subscriber%','%movie%','%album%','%song%','%award%','%suit%','%wear%')
                THEN 'Entertainment'
        END,
        'Other'
    ) AS category,
    volume,
    open_interest,
    liquidity,
    active,
    closed,
    archived,
    is_trending,
    tags,
    series,
    markets,
    series[0]:title::VARCHAR AS series_title,
    ARRAY_SIZE(markets) AS market_count,
    extraction_timestamp
FROM with_tag_labels
