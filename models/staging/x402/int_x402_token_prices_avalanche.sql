{{
    config(
        materialized="incremental",
        unique_key=["date", "contract_address"],
        incremental_strategy="merge",
        snowflake_warehouse="X402",
        cluster_by=["date", "contract_address"],
        on_schema_change="append_new_columns"
    )
}}

-- Intermediate model for Avalanche token prices from Coingecko
-- Extracted to avoid repeated macro calls in downstream models
-- Materialized incrementally to reduce scan costs

WITH token_prices AS (
    {{ get_coingecko_prices_on_chains(['avalanche']) }}
)

SELECT
    date,
    chain,
    LOWER(contract_address) AS contract_address,
    decimals,
    symbol,
    price
FROM token_prices
{% if is_incremental() %}
    WHERE date >= (SELECT DATEADD('day', -7, MAX(date)) FROM {{ this }})
{% endif %}
