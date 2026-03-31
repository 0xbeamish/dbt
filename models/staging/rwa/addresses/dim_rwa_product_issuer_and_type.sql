{{
    config(
        materialized="table",
        snowflake_warehouse="RWA",
    )
}}

SELECT symbol, issuer_id, issuer_friendly_name, product_type FROM
    (
        VALUES
            ('BUIDL', 'blackrock', 'BlackRock', 'Treasury'),
            ('TBILL', 'openeden', 'OpenEden', 'Treasury'),
            ('USDY', 'ondo', 'Ondo', 'Treasury'),
            ('OUSG', 'ondo', 'Ondo', 'Treasury'),
            ('USYC', 'hashnote', 'Hashnote', 'Treasury'),
            ('FOBXX', 'franklin_templeton', 'Franklin Templeton', 'Treasury'),
            ('PAXG', 'paxos', 'Paxos', 'Gold'),
            ('XAUT', 'tether', 'Tether', 'Gold'),
            ('WTGXX', 'wisdomtree', 'WisdomTree', 'Treasury'),
            ('USTB', 'superstate', 'Superstate', 'Treasury'),
            ('USTBL', 'spiko', 'Spiko', 'Treasury')
    ) as results(symbol, issuer_id, issuer_friendly_name, product_type)

UNION ALL

{# Ondo GM symbols — classified as Stock, ETF, or Commodity #}
SELECT
    symbol
    , 'ondo' AS issuer_id
    , 'Ondo' AS issuer_friendly_name
    , CASE
        WHEN symbol IN ('SPYon','QQQon','IVVon','IWMon','TLTon','AGGon','TIPon','IEFAon','VTIon','TQQQon','VWOon','EWZon') THEN 'ETF'
        WHEN symbol IN ('GLDon','SLVon','IAUon') THEN 'Commodity'
        ELSE 'Stock'
    END AS product_type
FROM {{ ref("fact_ondo_gm_symbols") }}

UNION ALL

{# xStocks (Backed Finance) — classified as Stock, ETF, or Commodity #}
SELECT
    symbol
    , 'xstocks' AS issuer_id
    , 'xStocks (Backed Assets)' AS issuer_friendly_name
    , CASE
        WHEN symbol IN ('SPYx','QQQx','TQQQx','VTIx') THEN 'ETF'
        WHEN symbol IN ('GLDx') THEN 'Commodity'
        ELSE 'Stock'
    END AS product_type
FROM {{ ref("xstocks_tokens") }}

UNION ALL

{# Dinari dShares — classified by product_type from seed #}
SELECT
    symbol
    , 'dinari' AS issuer_id
    , 'Dinari' AS issuer_friendly_name
    , product_type
FROM {{ ref("dinari_tokens") }}

UNION ALL

{# WisdomTree stock/ETF funds (Ethereum) — classified by product_type from seed #}
SELECT
    symbol
    , 'wisdomtree' AS issuer_id
    , 'WisdomTree' AS issuer_friendly_name
    , product_type
FROM {{ ref("wisdomtree_stock_tokens") }}

UNION ALL

{# Swarm Markets stock tokens (Polygon) #}
SELECT
    symbol
    , 'swarm' AS issuer_id
    , 'Swarm Markets' AS issuer_friendly_name
    , product_type
FROM {{ ref("swarm_stock_tokens") }}

UNION ALL

{# Superstate Opening Bell stock tokens (Solana) #}
SELECT
    symbol
    , 'superstate' AS issuer_id
    , 'Superstate' AS issuer_friendly_name
    , product_type
FROM {{ ref("superstate_opening_bell_tokens") }}

UNION ALL

{# Remora Markets stock tokens (Solana) #}
SELECT
    symbol
    , 'remora' AS issuer_id
    , 'Remora Markets' AS issuer_friendly_name
    , product_type
FROM {{ ref("remora_tokens") }}
