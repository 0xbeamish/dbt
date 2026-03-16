{{ config(
    materialized="incremental",
    unique_key=["date", "chain", "wallet_type"],
    snowflake_warehouse="STARGATE",
) }}

WITH raw_observations AS (
    SELECT
        block_timestamp
        , date_trunc('day', block_timestamp)::date AS date
        , 'Ethereum' AS chain
        , 'Treasury' AS wallet_type
        , balance_token / 1e18 AS wallet_balance
    FROM {{ ref("fact_ethereum_address_balances_by_token") }}
    WHERE
        lower(address) = lower('0x65bb797c2B9830d891D87288F029ed8dACc19705')
        AND lower(contract_address)
        = lower('0xAf5191B0De278C7286d6C7CC6ab6BB8A73bA2Cd6')
        {% if is_incremental() %}
            AND block_timestamp
            >= (SELECT dateadd('day', -3, max(t."DATE")) FROM {{ this }} AS t)
        {% endif %}

    UNION ALL

    SELECT
        block_timestamp
        , date_trunc('day', block_timestamp)::date AS date
        , 'Avalanche' AS chain
        , 'Treasury' AS wallet_type
        , balance_token / 1e18 AS wallet_balance
    FROM {{ ref("fact_avalanche_address_balances_by_token") }}
    WHERE
        lower(address) = lower('0x2B065946d41ADf43BBc3BaF8118ae94Ed19D7A40')
        AND lower(contract_address)
        = lower('0x2F6F07CDcf3588944Bf4C42aC74ff24bF56e7590')
        {% if is_incremental() %}
            AND block_timestamp
            >= (SELECT dateadd('day', -3, max(t."DATE")) FROM {{ this }} AS t)
        {% endif %}

    UNION ALL

    SELECT
        block_timestamp
        , date_trunc('day', block_timestamp)::date AS date
        , 'BSC' AS chain
        , 'Treasury' AS wallet_type
        , balance_token / 1e18 AS wallet_balance
    FROM {{ ref("fact_bsc_address_balances_by_token") }}
    WHERE
        lower(address) = lower('0x6e690075eedBC52244Dd4822D9F7887d4f27442F')
        AND lower(contract_address)
        = lower('0xB0D502E938ed5f4df2E681fE6E419ff29631d62b')
        {% if is_incremental() %}
            AND block_timestamp
            >= (SELECT dateadd('day', -3, max(t."DATE")) FROM {{ this }} AS t)
        {% endif %}

    UNION ALL

    SELECT
        block_timestamp
        , date_trunc('day', block_timestamp)::date AS date
        , 'Polygon' AS chain
        , 'Treasury' AS wallet_type
        , balance_token / 1e18 AS wallet_balance
    FROM {{ ref("fact_polygon_address_balances_by_token") }}
    WHERE
        lower(address) = lower('0x47290DE56E71DC6f46C26e50776fe86cc8b21656')
        AND lower(contract_address)
        = lower('0x2F6F07CDcf3588944Bf4C42aC74ff24bF56e7590')
        {% if is_incremental() %}
            AND block_timestamp
            >= (SELECT dateadd('day', -3, max(t."DATE")) FROM {{ this }} AS t)
        {% endif %}

    UNION ALL

    SELECT
        block_timestamp
        , date_trunc('day', block_timestamp)::date AS date
        , 'Arbitrum' AS chain
        , 'Treasury' AS wallet_type
        , balance_token / 1e18 AS wallet_balance
    FROM {{ ref("fact_arbitrum_address_balances_by_token") }}
    WHERE
        lower(address) = lower('0x9CD50907aeb5D16F29Bddf7e1aBb10018Ee8717d')
        AND lower(contract_address)
        = lower('0x6694340fc020c5E6B96567843da2df01b2CE1eb6')
        {% if is_incremental() %}
            AND block_timestamp
            >= (SELECT dateadd('day', -3, max(t."DATE")) FROM {{ this }} AS t)
        {% endif %}

    UNION ALL

    SELECT
        block_timestamp
        , date_trunc('day', block_timestamp)::date AS date
        , 'Optimism' AS chain
        , 'Treasury' AS wallet_type
        , balance_token / 1e18 AS wallet_balance
    FROM {{ ref("fact_optimism_address_balances_by_token") }}
    WHERE
        lower(address) = lower('0x392AC17A9028515a3bFA6CCe51F8b70306C6bd43')
        AND lower(contract_address)
        = lower('0x296F55F8Fb28E498B858d0BcDA06D955B2Cb3f97')
        {% if is_incremental() %}
            AND block_timestamp
            >= (SELECT dateadd('day', -3, max(t."DATE")) FROM {{ this }} AS t)
        {% endif %}

    UNION ALL

    SELECT
        block_timestamp
        , date_trunc('day', block_timestamp)::date AS date
        , 'Base' AS chain
        , 'Treasury' AS wallet_type
        , balance_token / 1e18 AS wallet_balance
    FROM {{ ref("fact_base_address_balances_by_token") }}
    WHERE
        lower(address) = lower('0x81EAb64E630C4a2E3E849268A6B64cb76D1C8109')
        AND lower(contract_address)
        = lower('0xE3B53AF74a4BF62Ae5511055290838050bf764Df')
        {% if is_incremental() %}
            AND block_timestamp
            >= (SELECT dateadd('day', -3, max(t."DATE")) FROM {{ this }} AS t)
        {% endif %}

    UNION ALL

    SELECT
        block_timestamp
        , date_trunc('day', block_timestamp)::date AS date
        , 'Ethereum' AS chain
        , 'Vesting' AS wallet_type
        , balance_token / 1e18 AS wallet_balance
    FROM {{ ref("fact_ethereum_address_balances_by_token") }}
    WHERE
        lower(address) = lower('0x8A27E7e98f62295018611DD681Ec47C7d9FF633A')
        AND lower(contract_address)
        = lower('0xAf5191B0De278C7286d6C7CC6ab6BB8A73bA2Cd6')
        {% if is_incremental() %}
            AND block_timestamp
            >= (SELECT dateadd('day', -3, max(t."DATE")) FROM {{ this }} AS t)
        {% endif %}
)

SELECT
    date
    , chain
    , wallet_type
    , wallet_balance
FROM raw_observations
QUALIFY
    row_number() OVER (
        PARTITION BY date, chain, wallet_type ORDER BY block_timestamp DESC
    ) = 1
