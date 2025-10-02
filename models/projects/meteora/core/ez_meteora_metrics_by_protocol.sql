{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
        database="METEORA",
        schema="core",
        alias="ez_metrics_by_protocol",
        tags=["ez_metrics"]
    )
}}

WITH coins_minted as (
    SELECT 
        block_timestamp::date as date,
        type as protocol,
        COUNT(distinct coins_minted_address) as coins_minted
    FROM {{ ref("fact_meteora_dbc_coins_minted") }}
    GROUP BY 1, 2
),
graduated_tokens_by_protocol as (
    SELECT
        date,
        c.type as protocol,
        COUNT(DISTINCT migrated_token) as tokens_graduated
    FROM {{ ref("fact_meteora_dbc_tokens_graduated") }} tg
    LEFT JOIN {{ ref("fact_meteora_dbc_coins_minted") }} c
        ON  tg.migrated_token = c.coins_minted_address
    GROUP BY 1, 2
)
SELECT 
    date,
    protocol,
    coins_minted,
    tokens_graduated
FROM coins_minted
LEFT JOIN graduated_tokens_by_protocol using(date, protocol)
