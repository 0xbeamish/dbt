{{
    config(
        materialized="table",
        snowflake_warehouse="X402"
    )
}}

-- Deterministic heuristic-rules engine for x402 seller categorisation.
--
-- Each rule is a CTE that pattern-matches URL or description to one category.
-- Rules are CONSERVATIVE: they only fire when the signal is unambiguous
-- (explicit launchpad/mint URLs, explicit "generate images" descriptions,
-- explicit paywall keywords, etc.). Anything ambiguous returns no row, and
-- those wallets fall through to the LLM tier (dim_x402_server_categories)
-- in dim_x402_sellers.
--
-- This is the priority-1 tier in dim_x402_sellers — manual override (0)
-- still wins, LLM (2) is the catch-all. Adding/removing/refining rules =
-- edit this file + dbt build, fully version-controlled and testable.
--
-- Initial coverage is intentionally narrow (3 categories: Token Launches,
-- AI-Generated Content, Premium Content & Paywalls). Three other categories
-- (Agent-to-Agent, Data-as-a-Service, Infrastructure & Utilities) are too
-- fuzzy for rules at this scope — left to LLM. Future PRs can widen as
-- repeating patterns surface in the triage queue.
--
-- Output schema is the same as dim_x402_server_categories so the union in
-- dim_x402_sellers is uniform: (server_wallet, category, url) plus a
-- rule_id column for audit / debugging.

WITH latest_labels AS (
    SELECT
        server_wallet
        , url
        , description
    FROM {{ source('DLT_LANDING_SERVER_LABELS', 'raw_server_labels') }}
    WHERE server_wallet IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY server_wallet
        ORDER BY snapshot_timestamp DESC
    ) = 1
)

-- Rule 1: Token Launches & Fair Mints — explicit launchpad/mint signal.
--   URL signal: launchpad subdomain, /mint or /claim path, common launchpad
--               vendor names in URL.
--   Description signal: explicit "launchpad", "fair mint", "presale",
--               "whitelist", "airdrop", "mint your X" phrases.
, rule_token_launch AS (
    SELECT
        server_wallet
        , url
        , 'Token Launches & Fair Mints' AS category
        , 'token_launch_keywords' AS rule_id
        , 1 AS rule_priority
    FROM latest_labels
    WHERE COALESCE(url, '') ILIKE ANY (
            '%launchpad%'
            , '%launch.%'
            , '%/mint%'  -- path-based only; subdomain `mint.` was too broad (dopamint.ai matched)
            , '%/claim%'
            , '%/airdrop%'
            , '%/presale%'
            , '%pump.%'
            , '%jumpad%'
            , '%punks%'
        )
        OR COALESCE(description, '') ILIKE ANY (
            '%launchpad%'
            , '%fair mint%'
            , '%fair launch%'
            , '%mint your %'
            , '%mint pass%'
            , '%presale%'
            , '%whitelist%'
            , '%airdrop%'
            , '%token launch%'
            , '%nft mint%'
            , '%mystery box%'
        )
)

-- Rule 2: AI-Generated Content — explicit media generation signal.
--   URL signal: image/video/audio generator paths, well-known generation
--               vendor names (replicate, flux, dalle, stable-diffusion).
--   Description signal: explicit "generate images/videos/audio" or
--               "text-to-X" phrases.
--   Deliberately narrow: a bare ".ai" domain or generic "AI" mention does
--   not fire (those could be agents, data APIs, or LLM gateways).
, rule_ai_generated AS (
    SELECT
        server_wallet
        , url
        , 'AI-Generated Content' AS category
        , 'ai_generation_keywords' AS rule_id
        , 2 AS rule_priority
    FROM latest_labels
    WHERE COALESCE(url, '') ILIKE ANY (
            -- Tightened: bare `/image` matched storage/CDN paths (image-upload,
            -- image-resize, image-proxy). Use specific paths only.
            '%/images/%'
            , '%/image-gen%'
            , '%/image/generate%'
            , '%/generate%'
            , '%replicate%'
            , '%/flux%'
            , '%dalle%'
            , '%stable-diffusion%'
            , '%/text-to-%'
            , '%dopamint%'
        )
        OR COALESCE(description, '') ILIKE ANY (
            '%image generation%'
            , '%generate images%'
            , '%generate high-quality images%'
            , '%generate videos%'
            , '%text-to-image%'
            , '%text-to-video%'
            , '%ai-generated%'
            , '%prompt-to-nft%'
        )
)

-- Rule 3: Premium Content & Paywalls — paywall/subscription/news signal.
--   URL signal: explicit paywall or subscription paths.
--   Description signal: paywall vocabulary; "news API" is a strong-enough
--               signal at this scope (news APIs are typically paid content).
, rule_premium AS (
    SELECT
        server_wallet
        , url
        , 'Premium Content & Paywalls' AS category
        , 'premium_keywords' AS rule_id
        , 3 AS rule_priority
    FROM latest_labels
    WHERE COALESCE(url, '') ILIKE ANY (
            '%/paywall%'
            , '%/subscribe%'
            , '%/subscription%'
            , '%/premium%'
        )
        OR COALESCE(description, '') ILIKE ANY (
            '%paywall%'
            , '%premium content%'
            , '%subscription%'
            , '%gated content%'
            , '%locked content%'
            -- 'news api' dropped: LLM consistently classifies these as Data-as-a-Service.
            -- Keep premium tier focused on explicit paywall/subscription vocabulary.
        )
)

, all_matches AS (
    SELECT * FROM rule_token_launch
    UNION ALL
    SELECT * FROM rule_ai_generated
    UNION ALL
    SELECT * FROM rule_premium
)

-- One wallet may match multiple rules (e.g. an NFT mint with image generation
-- in the description). Rule priority order matches the LLM prompt's priority
-- (Token Launches > AI > Premium), so the most specific category wins.
SELECT
    server_wallet
    , url
    , category
    , rule_id
FROM all_matches
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY LOWER(server_wallet)
    ORDER BY rule_priority
) = 1
