{{
    config(
        materialized="incremental",
        unique_key="date",
        incremental_strategy="merge",
        snowflake_warehouse="FOUR_MEME",
    )
}}

WITH four_meme_fee_receivers AS (
    SELECT column1 AS address
    FROM (VALUES
        ('0x48735904455eda3aa9a0c9e43ee9999c795e30b9'),
        ('0x55d571b7475f4382c2a15d24a7c864ca679407c4'),
        ('0x60be34554f193f4f6862b0e12dc16ba30163d6d0'),
        ('0x31120f443365efa63330d2d962f537ae28f0d672'),
        ('0xf89b36b36a634745eefbbf17d5f777a494f8b6f7'),
        ('0xc1865a53609eaec415b530632f43f4297392b224'),
        ('0xaac9b5c6bc7d8be29a4021138f8a0b29e557ff90'),
        ('0xbb389e252bdf9d55332d217d9fe06bed43b23c2f'),
        ('0xc1d73ed52f810db8a2c1a5785c5b743f1996dbb4'),
        ('0x15eb4cbc2c53bf6cdbe49711e8b2e97d2712439a'),
        ('0xb5afc2f8836682afd5a711ad555e7fd55ec38a20'),
        ('0x060aeca503f7383fe8fba8c9659ee0b8bf637077'),
        ('0x0232fca3f2e8bb567e851151c396ceb3d0d47c11'),
        ('0x821cfb3921bae561fbf9527fdc5a4285468740aa'),
        ('0xb10c5381fc00bc8296016ec21b7e29a852414c48')
    )
),

four_meme_factories AS (
    SELECT column1 AS address
    FROM (VALUES
        ('0x5c952063c7fc8610ffdb798152d69f0b9550762b'),
        ('0xec4549cadce5da21df6e6422d448034b5233bfbc')
    )
),

native AS (
    SELECT
        DISTINCT tx_hash,
        block_timestamp::date AS date,
        SUM(amount_usd) AS fees,
        COUNT(DISTINCT tx_hash) AS txns
    FROM {{ source("BSC_FLIPSIDE", "ez_native_transfers") }}
    WHERE lower(to_address) IN (SELECT address FROM four_meme_fee_receivers)
        AND lower(from_address) IN (SELECT address FROM four_meme_factories)
        {% if is_incremental() %}
        AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2
),

erc20 AS (
    SELECT
        DISTINCT tx_hash,
        block_timestamp::date AS date,
        SUM(amount_usd) AS fees,
        COUNT(DISTINCT tx_hash) AS txns
    FROM {{ source("BSC_FLIPSIDE", "ez_token_transfers") }}
    WHERE lower(to_address) IN (SELECT address FROM four_meme_fee_receivers)
        AND lower(from_address) IN (SELECT address FROM four_meme_factories)
        {% if is_incremental() %}
        AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2
),

all_fees AS (
    SELECT date, tx_hash, fees, txns FROM native
    UNION
    SELECT date, tx_hash, fees, txns FROM erc20
)

SELECT
    date,
    SUM(fees) AS fees,
    SUM(fees) * 100 AS volume,
    SUM(txns) AS trades
FROM (
    SELECT DISTINCT tx_hash, date, fees, txns
    FROM all_fees
)
GROUP BY 1
ORDER BY 1
