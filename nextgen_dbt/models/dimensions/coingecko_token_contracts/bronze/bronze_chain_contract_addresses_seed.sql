{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="chain_contract_addresses_seed",
    materialized="incremental",
    unique_key=["coingecko_token_id", "chain", "contract_address"],
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL",
    database="BRONZE",
    schema="COINGECKO_TOKEN_CONTRACTS"
) }}

-- Bronze layer: Process dim_chain_contract_addresses seed
-- Normalize column names, apply Stellar normalization, and lowercase addresses
-- Seed file already has correct decimals (7 for Stellar), so no decimals adjustment needed
--
-- LEGACY MAPPING:
--   - Maps to: dim_coingecko_token_map.sql
--   - CTE: token_metadata UNION (lines 33-42) - manually_added_tokens_seed portion
--   - Legacy: ref("manually_added_tokens_seed") (line 42)
--   - Legacy: null as json (line 35)
--   - Legacy: coingecko_token_id, symbol, chain, contract_address as address, decimals (lines 36-40)
--   - Legacy: priority = 2 (line 41)
--   - NextGen: Seed renamed from manually_added_tokens_seed to dim_chain_contract_addresses_seed
--   - NextGen: Also applies Stellar normalization (moved from legacy stellar_adjusted CTE)
--
-- INCREMENTAL PROCESSING:
--   - Step 1: Reads all rows from seed (via RAW view)
--   - Step 2: Applies business logic (Stellar normalization, address lowercasing)
--   - Step 3: Filters out existing (coingecko_token_id, chain, contract_address) pairs from Bronze table
--   - Unique Key: ["coingecko_token_id", "chain", "contract_address"] - preserves all historical mappings
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Important: Seed is static, so incremental runs typically process 0 rows (unless seed file changed)
--   - Example: If seed file is updated with 5 new rows, Bronze processes only the 5 new rows (filters out existing rows)
--   - Rationale: Seed changes are detected by comparing all seed rows to existing Bronze table

with seed_data as (
    select
        lower(coingecko_token_id) as coingecko_token_id,
        chain,
        contract_address,
        cast(null as variant) as json,  -- Seed doesn't have JSON metadata, cast to VARIANT to match bronze_chain_contract_addresses_coingecko
        symbol,
        decimals,
        2 as priority  -- Seed has priority 2 (lower than metadata priority 1)
    from {{ ref("raw_chain_contract_addresses_seed") }}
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
        case when lower(chain) = 'stellar' then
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
        decimals,  -- Seed already has correct decimals (7 for Stellar)
        priority
    from seed_data
)

select
    coingecko_token_id,
    chain,
    contract_address,
    json,
    symbol,
    decimals,
    priority,
    'dim_chain_contract_addresses_seed' as source_system,
    current_timestamp::timestamp_ntz as ingested_at
from normalized
{% if is_incremental() %}
    -- Incremental filter: Only process rows that don't already exist in Bronze table
    -- Filter is applied after normalization to match on normalized contract_address (unique_key)
    where (coingecko_token_id, chain, contract_address) not in (
        select coingecko_token_id, chain, contract_address from {{ this }}
    )
{% endif %}

