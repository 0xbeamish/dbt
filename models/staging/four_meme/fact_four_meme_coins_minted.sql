{{
    config(
        materialized="table",
        snowflake_warehouse="FOUR_MEME",
    )
}}


SELECT
    DATE(block_timestamp) AS date,
    contract_address AS mint_address
FROM
    {{ source("BSC_FLIPSIDE", "ez_token_transfers") }}
WHERE
    (
        LOWER(to_address) IN (
            LOWER('0xEC4549caDcE5DA21Df6E6422d448034B5233bFbC'),
            LOWER('0x5c952063c7fc8610FFDB798152D69F0B9550762b'),
            LOWER('0x8D68E48bAEe3264eCd62A8B85B80F8558Cc1b499'),
            LOWER('0x757eba15a64468e6535532fcF093Cef90e226F85')
        )
    )
    AND LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000')
GROUP BY date, contract_address
ORDER BY date