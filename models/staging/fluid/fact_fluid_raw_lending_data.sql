{{ 
    config(
        materialized="table",
        snowflake_warehouse="FLUID"
    ) 
}}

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