{{ 
    config(
        materialized="table",
        snowflake_warehouse="FLUID"
    ) 
}}

/*
    Fluid Raw Lending Data — Parsed from RPC Extraction

    Source: LANDING_DATABASE.PROD_LANDING.raw_fluid_lending_data
    Extracted by Dagster calling LiquidityResolver.getOverallTokensData() daily
    per chain. Each extraction row contains two parallel arrays:

      all_overall_tokens_data: array of OverallTokenData structs (one per token)
      listed_tokens: array of token addresses (same order)

    The arrays share an index — listed_tokens[i] is the address for
    all_overall_tokens_data[i]. We flatten both and join on index to get
    (token_address, struct_fields) pairs.

    OverallTokenData struct fields (by array position):
      [0]  borrow_rate          — annual borrow rate in basis points (1 = 0.01%)
      [1]  supply_rate          — annual supply rate in basis points
      [2]  fee                  — protocol take rate in basis points
      [3]  last_stored_utilization
      [4]  storage_update_threshold
      [5]  last_update_timestamp
      [6]  supply_exchange_price — exchange rate for supply tokens (scaled by 1e18)
      [7]  borrow_exchange_price — exchange rate for borrow tokens (scaled by 1e18)
      [8]  supply_raw_interest  — total raw supply interest (in smallest units)
      [9]  supply_interest_free — supply interest that is fee-exempt
      [10] borrow_raw_interest  — total raw borrow interest (in smallest units)
      [11] borrow_interest_free — borrow interest that is fee-exempt
      [12] total_supply         — total supply in raw token units
      [13] total_borrow         — total borrows in raw token units
      [14] revenue              — cumulative protocol revenue accumulator (in token units)
      [15] max_utilization      — (current ABI only, absent in legacy)
      [16] rate_data_array      — nested RateData struct ([15] in legacy ABI)

    ABI versioning:
      'current': has max_utilization at [15], rate_data at [16]
      legacy:    no max_utilization, rate_data at [15]

    listed_tokens backfill:
      Some early extractions are missing listed_tokens. The backfilled_tokens CTE
      carries forward the last known value per chain using LAST_VALUE IGNORE NULLS.

    scaling_factor:
      Tokens with very large borrow_raw_interest values (>18 digits) use a
      12-digit scaling factor; others use 0. This adjusts the interest_fees
      calculation in fact_fluid_lending_metrics_by_token.

    Chains: Ethereum, Arbitrum, Base, Polygon, Plasma
    Grain: one row per (date, chain, token_address)
*/

with base as (
    SELECT
        a.value:all_overall_tokens_data as all_overall_tokens_data,
        a.value:listed_tokens as listed_tokens,
        a.value:date::date as date,
        a.value:chain::string as chain,
        a.value:abi_type::string as abi_type,
        a.value:liquidity_resolver::string as liquidity_resolver
    FROM
        {{ source('PROD_LANDING', 'raw_fluid_lending_data') }},
        lateral flatten (input => parse_json(source_json)) a
    QUALIFY row_number() OVER (PARTITION BY date, chain ORDER BY extraction_date DESC) = 1
)
, backfilled_tokens as (
    SELECT
        all_overall_tokens_data,
        coalesce(listed_tokens, 
        last_value(listed_tokens IGNORE NULLS) OVER (
                PARTITION BY chain
                ORDER BY date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
                )  as listed_tokens,
        date,
        chain,
        abi_type,
        liquidity_resolver
    FROM base
)
-- Flatten both arrays separately, preserving their index
, tokens_data_flattened as (
    SELECT
        date,
        chain,
        liquidity_resolver,
        abi_type,
        b.value as token_array,
        b.index as token_index
    FROM backfilled_tokens,
    lateral flatten (input => all_overall_tokens_data) b
),

listed_tokens_flattened as (
    SELECT
        date,
        chain,
        liquidity_resolver,
        abi_type,
        c.value::string as token_address,
        c.index as listed_token_index
    FROM backfilled_tokens,
    lateral flatten (input => listed_tokens) c
),

-- Join the flattened arrays by their index - this is the key step!
joined_token_data as (
    SELECT
        tdf.date,
        tdf.chain,
        tdf.liquidity_resolver,
        tdf.abi_type,
        tdf.token_index,
        tdf.token_array,
        ltf.token_address
    FROM tokens_data_flattened tdf
    JOIN listed_tokens_flattened ltf 
        ON tdf.date = ltf.date 
        AND tdf.chain = ltf.chain 
        AND tdf.liquidity_resolver = ltf.liquidity_resolver
        AND tdf.abi_type = ltf.abi_type
        AND tdf.token_index = ltf.listed_token_index  -- Join on array index!
),

parsed_overall_data AS (
    SELECT
        date,
        chain,
        liquidity_resolver,
        abi_type,
        token_index,
        token_address,  -- Now we have the actual token address!
        -- Parse OverallTokenData struct fields
        token_array[0]::NUMBER as borrow_rate,
        token_array[1]::NUMBER as supply_rate,
        token_array[2]::NUMBER as fee,
        token_array[3]::NUMBER as last_stored_utilization,
        token_array[4]::NUMBER as storage_update_threshold,
        token_array[5]::NUMBER as last_update_timestamp,
        token_array[6]::NUMBER as supply_exchange_price,
        token_array[7]::NUMBER as borrow_exchange_price,
        token_array[8]::NUMBER as supply_raw_interest,
        token_array[9]::NUMBER as supply_interest_free,
        token_array[10]::NUMBER as borrow_raw_interest,
        token_array[11]::NUMBER as borrow_interest_free,
        token_array[12]::NUMBER as total_supply,
        token_array[13]::NUMBER as total_borrow,
        token_array[14]::NUMBER as revenue,
        case when abi_type = 'current' then token_array[15]::NUMBER else null end as max_utilization,
        -- Extract RateData struct
        case when abi_type = 'current' then token_array[16] else token_array[15] end as rate_data_array
    FROM joined_token_data
),

parsed_rate_data AS (
    SELECT
        date,
        chain,
        liquidity_resolver,
        abi_type,
        token_index,
        token_address,
        borrow_rate,
        supply_rate,
        fee,
        last_stored_utilization,
        storage_update_threshold,
        last_update_timestamp,
        supply_exchange_price,
        borrow_exchange_price,
        supply_raw_interest,
        supply_interest_free,
        borrow_raw_interest,
        borrow_interest_free,
        total_supply,
        total_borrow,
        revenue,
        max_utilization,
        -- Parse RateData struct
        rate_data_array[0]::NUMBER as rate_data_version,
        rate_data_array[1] as rate_data_v1_params,
        rate_data_array[2] as rate_data_v2_params
    FROM parsed_overall_data
)

SELECT
    date,
    chain,
    liquidity_resolver,
    abi_type,
    token_index,
    token_address,
    borrow_rate,
    supply_rate,
    fee,
    last_stored_utilization,
    storage_update_threshold,
    TO_TIMESTAMP(last_update_timestamp) as last_update_timestamp_converted,
    supply_exchange_price,
    borrow_exchange_price,
    supply_raw_interest,
    supply_interest_free,
    borrow_raw_interest,
    borrow_interest_free,
    total_supply,
    total_borrow,
    revenue,
    max_utilization,
    rate_data_version,
    CASE WHEN length(borrow_raw_interest::string) > 18
            THEN  12
            ELSE  0
        END AS scaling_factor -- used to convert raw interest to interest free
FROM parsed_rate_data