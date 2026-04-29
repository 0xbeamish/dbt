{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="chain_contract_addresses_coingecko",
    materialized="incremental",
    unique_key=["coingecko_token_id", "chain", "contract_address"],
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL",
    database="BRONZE",
    schema="COINGECKO_TOKEN_CONTRACTS"
) }}

-- Bronze layer: Map CoinGecko chain names to our internal chain names
-- Business logic: Chain name normalization, Stellar normalization, address lowercasing
-- Matches legacy dim_coingecko_token_map logic
--
-- LEGACY MAPPING:
--   - Maps to: dim_coingecko_token_map.sql (entire file, lines 1-78)
--   - This bronze model combines: max_extraction CTE, token_metadata CTE (CoinGecko portion), and stellar_adjusted CTE
--
-- INCREMENTAL PROCESSING:
--   - Step 1: Gets max(extraction_date) from RAW table (only processes latest extraction)
--   - Step 2: Filters RAW to extraction_date = max(extraction_date) (newest extraction only)
--   - Step 3: Applies business logic (chain mapping, Stellar normalization, address lowercasing)
--   - Step 4: Filters out existing (coingecko_token_id, chain, contract_address) pairs from Bronze table
--   - Unique Key: ["coingecko_token_id", "chain", "contract_address"] - preserves all historical mappings (not just latest extraction)
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Important: Only processes latest extraction_date from RAW, but preserves all historical mappings in Bronze
--   - Example: If RAW has extraction_date = '2025-01-10' with updated metadata for bitcoin on ethereum,
--     Bronze processes it and filters out existing (bitcoin, ethereum, contract_address) if it already exists (but merge will update it if metadata changed)

with max_extraction as (
    -- Legacy: dim_coingecko_token_map.sql max_extraction CTE (lines 2-6)
    -- Gets max extraction_date to filter to latest metadata
    select max(extraction_date) as max_date
    from {{ ref("raw_chain_contract_addresses_coingecko") }}
),

token_metadata as (
    -- Legacy: dim_coingecko_token_map.sql token_metadata CTE (lines 7-32)
    -- Processes CoinGecko metadata (not seed data - seed handled in separate bronze model)
    select
        lower(r.coingecko_token_id) as coingecko_token_id,
        r.symbol,
        -- Legacy: dim_coingecko_token_map.sql chain mapping (lines 13-22)
        -- TODO: Replace hardcoded CASE with dim_chains lookup when available
        -- Future: Join to dim_chains on coingecko_chain_name = r.chain_raw
        --   Example: select dc.chain_name from dim_chains dc where dc.coingecko_chain_name = r.chain_raw
        -- This will centralize chain mapping logic and make it easier to add new chains
        -- Map CoinGecko chain names to our internal chain names (temporary hardcoded mapping)
        case 
            when r.chain_raw = 'binance-smart-chain' then 'bsc'
            when r.chain_raw = 'arbitrum-one' then 'arbitrum'
            when r.chain_raw = 'optimistic-ethereum' then 'optimism'
            when r.chain_raw = 'polygon-pos' then 'polygon'
            when r.chain_raw = 'sei-v2' then 'sei'
            when r.chain_raw = 'world-chain' then 'worldchain'
            when r.chain_raw = 'plume-network' then 'plume'
            else r.chain_raw
        end as chain,
        r.contract_address,
        r.decimals,
        r.json,
        1 as priority  -- Metadata has priority 1 (seed has priority 2)
    from {{ ref("raw_chain_contract_addresses_coingecko") }} r
    where r.extraction_date = (select max_date from max_extraction)
        and r.chain_raw is not null
        and r.chain_raw <> ''
        and r.contract_address is not null
        and r.contract_address <> ''
        and r.decimals is not null
),

normalized as (
    select
        coingecko_token_id,
        chain,
        -- Stellar address normalization:
        -- Stellar tokens use a 'symbol-issuer' format, but CoinGecko data comes in 3 variants:
        --   1. 'symbol:issuer' (colon separator) → normalize to 'symbol-issuer'
        --   2. 'symbol-issuer' (hyphen separator) → already correct, just lowercase
        --   3. 'issuer' (no symbol prefix) → prepend symbol to get 'symbol-issuer'
        -- All other chains: just lowercase the address
        case
            when lower(chain) = 'stellar' then
                case 
                    when lower(contract_address) like '%:%' then
                        -- Variant 1: Replace colon with hyphen
                        lower(replace(contract_address, ':', '-'))
                    when lower(contract_address) like '%-%' then
                        -- Variant 2: Already correct format, just lowercase
                        lower(contract_address)
                    else
                        -- Variant 3: Prepend symbol to issuer-only address
                        lower(symbol || '-' || contract_address)
                end
            else 
                -- All other chains: just lowercase
                lower(contract_address)
        end as contract_address,
        json,
        symbol,
        -- Stellar tokens are stored as ONLY 7 decimals on the ledger (regardless of CoinGecko data)
        case when lower(chain) = 'stellar' then 7 else decimals end as decimals,
        priority
    from token_metadata
)

select
    coingecko_token_id,
    chain,
    contract_address,
    json,
    symbol,
    decimals,
    priority,
    -- Metadata
    'raw_coingecko_token_metadata' as source_system,
    current_timestamp::timestamp_ntz as ingested_at
from normalized
{% if is_incremental() %}
    where (coingecko_token_id, chain, contract_address) not in (
        select coingecko_token_id, chain, contract_address from {{ this }}
    )
{% endif %}

