{{config(enabled=false,materialized="table",snowflake_warehouse="MYX")}}

WITH 
    max_lp_asset_extraction AS (
        SELECT MAX(extraction_date) AS max_date
        FROM {{ source("PROD_LANDING", "raw_myx_lp_assets") }}
    )
    , max_pool_extraction AS (
        SELECT MAX(extraction_date) AS max_date
        FROM {{ source("PROD_LANDING", "raw_myx_pairs") }}
    )
    , extracted_data AS (
        SELECT
            value:date::date AS date,
            value:chainId::number AS chain_id,
            value:chainName::string AS chain,
            value:pairId::number AS pair_id,
            value:baseSize::number AS base_size,
            value:baseValue::number AS base_value,
            value:quoteSize::number AS quote_size
        FROM
            {{ source("PROD_LANDING", "raw_myx_lp_assets") }},
            lateral flatten(input => parse_json(source_json))
        WHERE extraction_date = (SELECT max_date FROM max_lp_asset_extraction)
    )
    , extracted_pools AS (
        SELECT
            value:chainId::number AS chain_id,
            value:chainName::string AS chain,
            value:pairId::number AS pair_id,
            value:label::string AS pair_name
        FROM
            {{ source("PROD_LANDING", "raw_myx_pairs") }},
            lateral flatten(input => parse_json(source_json))
        WHERE extraction_date = (SELECT max_date FROM max_pool_extraction)
    )
SELECT 
    ed.date
    , ed.chain_id
    , CASE WHEN ed.chain IS NOT NULL THEN ed.chain ELSE 'scroll' END AS chain
    , ep.pair_id
    , CASE WHEN ep.pair_name IS NOT NULL THEN ep.pair_name ELSE 'Other' END AS pair_name
    , COALESCE(ed.base_value, 0) + COALESCE(ed.quote_size, 0) AS tvl -- You can sum with quote size as the quote asset is always USDT
FROM extracted_data ed 
FULL JOIN extracted_pools ep
    ON ed.chain_id = ep.chain_id AND ed.pair_id = ep.pair_id