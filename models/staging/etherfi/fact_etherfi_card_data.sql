{{
    config(
        materialized="table",
        snowflake_warehouse="ETHERFI"
    )
}}

-- schema, day, num_txns cards spend_usd cashback_usd new_cards

SELECT 
    left(a.value:day::string, 10)::date as date,
    a.value:num_txns::int as num_txns,
    a.value:cards::int as cards,
    a.value:spend_usd::decimal as spend_usd,
    a.value:cashback_usd::decimal as cashback_usd,
    a.value:new_cards::int as new_cards
FROM {{ source("PROD_LANDING", "raw_dune_card_data") }},
lateral flatten (input => parse_json(source_json)) a
QUALIFY row_number() over (partition by a.value:day order by extraction_date desc) = 1
ORDER BY 1 ASC