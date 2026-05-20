{{config(enabled=false,materialized="table",snowflake_warehouse="MYX")}}

with
    max_fees_extraction AS (
        SELECT MAX(extraction_date) AS max_date
        FROM {{ source("PROD_LANDING", "raw_myx_trading_fees") }}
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
            value:referralRebate::number AS referral_rebate,
            value:tradingFee::number AS trading_fee,
            value:vipTradingFee::number AS vip_trading_fee
        FROM
            {{ source("PROD_LANDING", "raw_myx_trading_fees") }},
            lateral flatten(input => parse_json(source_json))
        WHERE extraction_date = (SELECT max_date FROM max_fees_extraction)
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
    , ed.referral_rebate
    , ed.trading_fee
    , ed.vip_trading_fee
    , ed.trading_fee + ed.vip_trading_fee AS cumulative_fees
    , cumulative_fees * 0.25 AS cumulative_treasury_fee_allocation
    , cumulative_fees * 0.4 AS cumulative_lp_fee_allocation
    , cumulative_treasury_fee_allocation AS cumulative_revenue
FROM extracted_data ed 
LEFT JOIN extracted_pools ep
    ON ed.chain_id = ep.chain_id AND ed.pair_id = ep.pair_id
WHERE ed.date < to_date(sysdate())
ORDER BY ed.date DESC