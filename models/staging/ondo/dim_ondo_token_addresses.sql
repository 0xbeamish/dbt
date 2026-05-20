{{
    config(
        materialized="table",
        snowflake_warehouse="ONDO"
    )
}}

-- Authoritative Ondo GM token universe.
--
-- ARCHITECTURE: events PRIMARY, seed ENRICHMENT, filter at consumer (not at dim).
--
--   PRIMARY (per chain, auto-discovers new deployments):
--     - Ethereum / BSC / HyperEVM: factory event topic
--       0x7a17f95e4511303523685c183ebe78033998e1dfe6e39cfcec71d2a554524623
--       (event_name = NewGMTokenDeployed). Payload: (name, ticker, proxy).
--     - Solana: SPL mints authored by Ondo's GM mint authority
--       9foMHsSDq7nMg4WPusSz9eY7tyxyukqborA8GyU5cUxD. Single authority for
--       all 265 mints as of 2026-05-12 [MEASURED]. If Ondo rotates / adds
--       authorities, append to the IN list below.
--
--   ENRICHMENT (LEFT JOIN from seeds/ondo_gm_tokens.csv):
--     symbol_canonical, name_canonical, product_type. Provides human metadata
--     that on-chain payloads don't carry (Solana especially: SPL mint actions
--     have no symbol field at all).
--
--   FILTER LAYERING:
--     Dim keeps everything (test, deprecated, orphans) so analysts can debug.
--     Downstream consumers feeding ez_metrics filter `WHERE NOT t_prefixed`.
--     This way the dim is an honest superset; metrics are the curated view.
--
-- RECONCILIATION IDENTITY:
--     events ⊇ partner_csv     (event-derived should be a superset)
--     csv_only_orphan rows     → seed advertises an address with no on-chain
--                                  bytecode under Ondo's authority/factory.
--                                  Should always be 0; non-zero = data bug.
--     event_only rows          → on-chain exists but not in seed
--                                  (test, deprecated, or pre-announce).

WITH
    eth_events AS (
        SELECT
            'ethereum'                          AS chain
            , LOWER(decoded_log:proxy::STRING)  AS token_address
            , decoded_log:ticker::STRING        AS symbol_raw_onchain
            , decoded_log:name::STRING          AS name_raw_onchain
            , MIN(block_number)                 AS first_seen_block
            , MIN(block_timestamp)              AS first_seen_ts
        FROM {{ ref("fact_ethereum_decoded_events") }}
        WHERE LOWER(topic_zero) = LOWER('0x7a17f95e4511303523685c183ebe78033998e1dfe6e39cfcec71d2a554524623')
        GROUP BY 1, 2, 3, 4
    )

    , bsc_events AS (
        SELECT
            'bsc'                               AS chain
            , LOWER(decoded_log:proxy::STRING)  AS token_address
            , decoded_log:ticker::STRING        AS symbol_raw_onchain
            , decoded_log:name::STRING          AS name_raw_onchain
            , MIN(block_number)                 AS first_seen_block
            , MIN(block_timestamp)              AS first_seen_ts
        FROM {{ ref("fact_bsc_decoded_events") }}
        WHERE LOWER(topic_zero) = LOWER('0x7a17f95e4511303523685c183ebe78033998e1dfe6e39cfcec71d2a554524623')
        GROUP BY 1, 2, 3, 4
    )

    , hyperevm_events AS (
        SELECT
            'hyperevm'                          AS chain
            , LOWER(decoded_log:proxy::STRING)  AS token_address
            , decoded_log:ticker::STRING        AS symbol_raw_onchain
            , decoded_log:name::STRING          AS name_raw_onchain
            , MIN(block_number)                 AS first_seen_block
            , MIN(block_timestamp)              AS first_seen_ts
        FROM {{ ref("fact_hyperevm_decoded_events") }}
        WHERE LOWER(topic_zero) = LOWER('0x7a17f95e4511303523685c183ebe78033998e1dfe6e39cfcec71d2a554524623')
        GROUP BY 1, 2, 3, 4
    )

    , solana_mints AS (
        -- Solana SPL mint actions don't carry a symbol field in the program data,
        -- only the mint pubkey. Symbol/name come exclusively from the seed enrichment.
        SELECT
            'solana'                            AS chain
            , mint                              AS token_address      -- case-sensitive
            , NULL::VARCHAR                     AS symbol_raw_onchain
            , NULL::VARCHAR                     AS name_raw_onchain
            , MIN(block_id)                     AS first_seen_block
            , MIN(block_timestamp)              AS first_seen_ts
        FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_mint_actions') }}
        WHERE mint_authority IN (
            -- Enumerated 2026-05-12 [MEASURED]: single authority covers all 265 mints.
            -- Append here if Ondo rotates or adds authorities.
            '9foMHsSDq7nMg4WPusSz9eY7tyxyukqborA8GyU5cUxD'
        )
        GROUP BY 1, 2
    )

    , event_derived AS (
        SELECT * FROM eth_events
        UNION ALL SELECT * FROM bsc_events
        UNION ALL SELECT * FROM hyperevm_events
        UNION ALL SELECT * FROM solana_mints
    )

    , seed AS (
        SELECT
            chain
            -- Normalize EVM addresses to lowercase; preserve Solana case (base58 case-sensitive)
            , CASE WHEN chain IN ('ethereum', 'bsc', 'hyperevm') THEN LOWER(address) ELSE address END AS join_addr
            , symbol        AS symbol_canonical
            , name          AS name_canonical
            , product_type
        FROM {{ ref('ondo_gm_tokens') }}
    )

    , joined AS (
        SELECT
            e.chain
            , e.token_address
            , e.symbol_raw_onchain
            , e.name_raw_onchain
            , e.first_seen_block
            , e.first_seen_ts
            , s.symbol_canonical
            , s.name_canonical
            , s.product_type
        FROM event_derived e
        LEFT JOIN seed s
            ON e.chain = s.chain
           AND CASE WHEN e.chain IN ('ethereum', 'bsc', 'hyperevm') THEN LOWER(e.token_address) ELSE e.token_address END = s.join_addr
    )

    -- Surface csv_only_orphan rows (seed addresses with no on-chain creation event)
    -- as an explicit row so analysts can see the gap. Should always be empty.
    , seed_orphans AS (
        SELECT
            s.chain
            , s.join_addr                       AS token_address
            , NULL::VARCHAR                     AS symbol_raw_onchain
            , NULL::VARCHAR                     AS name_raw_onchain
            , NULL::NUMBER                      AS first_seen_block
            , NULL::TIMESTAMP                   AS first_seen_ts
            , s.symbol_canonical
            , s.name_canonical
            , s.product_type
        FROM seed s
        LEFT JOIN event_derived e
            ON e.chain = s.chain
           AND CASE WHEN s.chain IN ('ethereum', 'bsc', 'hyperevm') THEN LOWER(e.token_address) ELSE e.token_address END = s.join_addr
        WHERE e.token_address IS NULL
    )

    , unioned AS (
        SELECT * FROM joined
        UNION ALL
        SELECT * FROM seed_orphans
    )

SELECT
    chain
    , token_address
    , symbol_raw_onchain
    , name_raw_onchain
    , first_seen_block
    , first_seen_ts
    , symbol_canonical
    , name_canonical
    , product_type

    -- Backwards-compat columns (existing consumers reference `token`, `name`, `date`).
    , COALESCE(first_seen_ts::DATE, CURRENT_DATE())                  AS date
    , COALESCE(symbol_canonical, symbol_raw_onchain, token_address)  AS token
    , COALESCE(name_canonical, name_raw_onchain)                     AS name
    , NULL::VARCHAR                                                  AS transaction_hash
    , 'NewGMTokenDeployed'                                           AS event_name

    -- Source / classification flags. Downstream metric models filter on these.
    , (symbol_canonical IS NOT NULL)                                 AS in_partner_csv
    , (first_seen_block IS NOT NULL)                                 AS event_derived
    , (
        UPPER(COALESCE(symbol_canonical, symbol_raw_onchain, '')) LIKE 'T-%'
      )                                                              AS t_prefixed
    , CASE
        WHEN first_seen_block IS NULL THEN 'csv_only_orphan'
        WHEN symbol_canonical IS NULL AND UPPER(COALESCE(symbol_raw_onchain, '')) LIKE 'T-%' THEN 'test'
        WHEN symbol_canonical IS NULL                                  THEN 'event_only_deprecated_or_rebrand'
        ELSE                                                              'canonical'
      END                                                            AS source_class
FROM unioned
