{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_maker_sky_burns_staking",
        unique_key=["transaction_hash", "event_index", "code"],
    )
}}

WITH sky_burns_raw AS (
    SELECT
        block_timestamp AS ts,
        transaction_hash AS hash,
        event_index,
        SUM(rad / POW(10, 45)) AS value
    FROM {{ ref('fact_vat_move') }}
    WHERE src_address = lower('0xa950524441892a31ebddf91d3ceefa04bf454466') -- Vow
    AND dst_address = lower('0xbf7111f13386d23cb2fba5a538107a73f6872bcf') -- Splitter: Active
    {% if is_incremental() %}
    AND block_timestamp >= (SELECT MAX(block_timestamp) FROM {{ this }})
    {% endif %}
    GROUP BY block_timestamp, transaction_hash, event_index
),

sky_staking_raw AS (
    SELECT 
        block_timestamp AS ts,
        transaction_hash AS hash,
        event_index,
        wad AS value
    FROM {{ ref('fact_usdsjoin_exit') }}
    WHERE block_number >= 22617817 -- 2025-06-02 15:15 this block number is the one chosen by Steakhouse devs, not clear why -> https://dune.com/queries/6289715
    AND caller = lower('0xbf7111f13386d23cb2fba5a538107a73f6872bcf') -- Splitter: Active
    AND usr = lower('0x38E4254bD82ED5Ee97CD1C4278FAae748d998865') -- StakingRewards USDS Pool
    {% if is_incremental() %}
    AND block_timestamp >= (SELECT MAX(block_timestamp) FROM {{ this }})
    {% endif %}
)

-- Sky Burns: Decreased equity
SELECT
    ts,
    hash,
    31421 AS code, -- SKY Burns
    -value AS value,
    'USDS' AS token,
    'Sky Burns' AS descriptor,
    CAST(NULL AS VARCHAR) AS ilk
FROM sky_burns_raw

UNION ALL

-- Sky Burns: Increased USDS liability
SELECT
    ts,
    hash,
    21121 AS code, -- USDS (non-interest bearing)
    value AS value,
    'USDS' AS token,
    'Sky Burns' AS descriptor,
    CAST(NULL AS VARCHAR) AS ilk
FROM sky_burns_raw

UNION ALL

-- Sky Staking: Increased equity (reversing portion of burns allocated to staking)
SELECT
    ts,
    hash,
    31421 AS code, -- SKY Burns
    value AS value,
    'USDS' AS token,
    'Sky Staking Rewards' AS descriptor,
    CAST(NULL AS VARCHAR) AS ilk
FROM sky_staking_raw

UNION ALL

-- Sky Staking: SKY Staking Expenses
SELECT
    ts,
    hash,
    31640 AS code, -- SKY Staking Expenses
    -value AS value,
    'USDS' AS token,
    'Sky Staking Rewards' AS descriptor,
    CAST(NULL AS VARCHAR) AS ilk
FROM sky_staking_raw