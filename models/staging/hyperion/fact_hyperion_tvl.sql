{{
    config(
        materialized="table",
        snowflake_warehouse="APTOS_TVL_WH",
    )
}}

/*
Hyperion DEX TVL (Aptos)
- Historical: DeFiLlama (protocol ID 5480) before cutover date
- Going forward: Native scraper with token price conversion
- DEX TVL = sum of (reserve_a * price_a + reserve_b * price_b) for all pools
*/

WITH
    -- Get the earliest date from our scraper data
    scraper_start AS (
        SELECT MIN(DATE_TRUNC('day', snapshot_timestamp))::date AS cutover_date
        FROM {{ source('DLT_LANDING', 'raw_hyperion_tvl_by_pool') }}
    ),

    -- Historical data from DeFiLlama (before cutover)
    defillama_historical AS (
        SELECT
            date,
            tvl
        FROM {{ ref('fact_defillama_protocol_tvls') }}
        WHERE defillama_protocol_id = '5480'  -- Hyperion (Aptos)
            AND date < (SELECT cutover_date FROM scraper_start)
    ),

    -- Raw scraper data (from cutover onward)
    raw_pools AS (
        SELECT
            DATE_TRUNC('day', snapshot_timestamp)::date AS date,
            snapshot_timestamp,
            pool_address,
            token_a,
            token_b,
            reserve_a_raw,
            reserve_b_raw,
            ROW_NUMBER() OVER (
                PARTITION BY DATE_TRUNC('day', snapshot_timestamp), pool_address
                ORDER BY snapshot_timestamp DESC
            ) AS rn
        FROM {{ source('DLT_LANDING', 'raw_hyperion_tvl_by_pool') }}
    ),

    daily_pools AS (
        SELECT *
        FROM raw_pools
        WHERE rn = 1
    ),

    -- Token metadata for decimals
    -- Combines Flipside data with hardcoded values for known Aptos tokens
    flipside_decimals AS (
        SELECT DISTINCT
            LOWER(token_address) AS token_address,
            decimals
        FROM {{ source('APTOS_FLIPSIDE_PRICE', 'ez_hourly_token_prices') }}
        WHERE decimals IS NOT NULL
    ),

    -- Hardcoded decimals for known Aptos tokens not in Flipside
    -- Note: Most Aptos tokens use 8 decimals, stablecoins use 6, some BTC derivatives use 10
    known_decimals AS (
        SELECT token_address, decimals FROM (VALUES
            -- APT and derivatives (8 decimals)
            ('0xa', 8),
            ('0x1::aptos_coin::aptoscoin', 8),
            -- BTC derivatives - ABTC/XBTC use 10 decimals (confirmed from similar aBTC token)
            ('0xf599112bc3a5b6092469890d6a2f353f485a6193c9d36626b480704467d3f4c8', 10),  -- ABTC
            ('0x81214a80d82035a190fcb76b6ff3c0145161c3a9f33d137f2bbaee4cfec8a387', 10),  -- XBTC
            ('0x8e51106b139001f1f25a320066621a2e0d140724ee9be1d49aaf9e76ceb24d75', 10),  -- BRBTC
            ('0x75de592a7e62e6224d13763c392190fda8635ebb79c798a5e9dd0840102f3f93', 10),  -- FIABTC
            ('0xf764dbfd6999067ac052a8e722ae359bec389bd7dba19ead586801b99b81b075', 10),  -- UNIBTC
            -- Liquid staking tokens (8 decimals)
            ('0x111ae3e5bc816a5e63c2da97d0aa3886519e0cd5e4b046659fa35796bd11542a::stapt_token::stakedapt', 8),  -- Amnis stAPT
            ('0x84d7aeef42d38a5ffc3ccef853e1b82e4958659d16a7de736a29c55fbbeb0114::staked_aptos_coin::stakedaptoscoin', 8),  -- Tortuga tAPT
            ('0xd11107bdf0d6d7040c6c0bfbdecb6545191fdf13e8d8d259952f53e1713f61b5::staked_coin::stakedaptos', 8),  -- Ditto stAPT
            ('0xa259be733b6a759909f92815927fa213904df6540519568692caf0b068fe8e62', 8),  -- AMAPT (Hyperion wrapped amAPT)
            ('0xaef6a8c3182e076db72d64324617114cacf9a52f28325edc10b483f7f05da0e7', 8),  -- TRUAPT (TruFin Staked APT)
            -- LayerZero bridged tokens (8 decimals)
            ('0xcc8a89c8dce9693d354449f1f73e60e14e347417854f029db5bc8e7454008abb::coin::t', 8),  -- WETH
            ('0xae478ff7d83ed072dbc5e264250e67ef58f57c99d89b447efd8a0a2e8b2be76e::coin::t', 8),  -- WBTC
            -- DeFi tokens (8 decimals)
            ('0x6f986d146e4a90b828d8c12c14b6f4e003fdff11a8eecceceb63744363eaac01::mod_coin::mod', 8),  -- MOD
            ('0x7fd500c11216f0fe3095d0c4b8aa4d64a4e2e04f83758462f2b127255643615::thl_coin::thl', 8),  -- THL
            ('0x159df6b7689437016108a019fd5bef736bac692b6d4a1f10c941f6fbb9a74ca6::oft::cakeoft', 8),  -- CAKE
            -- Stablecoins (6 decimals)
            ('0xf22bede237a07e121b56d91a491eb7bcdfd1f5907926a9e58338f964a01b17fa::asset::usdc', 6),
            ('0xf22bede237a07e121b56d91a491eb7bcdfd1f5907926a9e58338f964a01b17fa::asset::usdt', 6),
            ('0x5e156f1207d0ebfa19a9eeff00d62a282278fb8719f4fab3a586a0a2c0fffbea::usdc::usdc', 6),
            ('0x8d87a65ba30e09357fa2edea2c80dbac296e5dec2b18287113500b902942929d::celer_coin_manager::usdtcoin', 6)  -- Celer USDT
        ) AS t(token_address, decimals)
    ),

    token_decimals AS (
        SELECT * FROM flipside_decimals
        UNION ALL
        SELECT * FROM known_decimals
        WHERE token_address NOT IN (SELECT token_address FROM flipside_decimals)
    ),

    -- Token prices from Flipside
    flipside_prices AS (
        SELECT
            DATE_TRUNC('day', hour)::date AS date,
            LOWER(token_address) AS token_address,
            AVG(price) AS price
        FROM {{ source('APTOS_FLIPSIDE_PRICE', 'ez_hourly_token_prices') }}
        GROUP BY 1, 2
    ),

    -- CoinGecko prices as fallback (for tokens not in Flipside)
    -- Note: CoinGecko maps to canonical addresses, not Hyperion's wrapped versions,
    -- so LST tokens (AMAPT, TRUAPT) use APT-pegged fallback instead
    coingecko_prices AS (
        SELECT
            cg.date,
            LOWER(tm.contract_address) AS token_address,
            cg.token_price_usd AS price
        FROM {{ ref('fact_coingecko_token') }} cg
        JOIN {{ ref('dim_coingecko_token_map') }} tm
            ON cg.coingecko_id = tm.coingecko_token_id
            AND LOWER(tm.chain) = 'aptos'
    ),

    -- Combined prices: prefer Flipside, fallback to CoinGecko
    prices AS (
        SELECT
            COALESCE(f.date, c.date) AS date,
            COALESCE(f.token_address, c.token_address) AS token_address,
            COALESCE(f.price, c.price) AS price
        FROM flipside_prices f
        FULL OUTER JOIN coingecko_prices c
            ON f.date = c.date AND f.token_address = c.token_address
    ),

    -- APT price lookup (for short address 0xa)
    apt_prices AS (
        SELECT
            DATE_TRUNC('day', hour)::date AS date,
            AVG(price) AS price
        FROM {{ source('APTOS_FLIPSIDE_PRICE', 'ez_hourly_token_prices') }}
        WHERE symbol = 'APT'
        GROUP BY 1
    ),

    -- APT-pegged tokens that should use APT price as fallback
    -- These are liquid staking tokens (AMAPT, TRUAPT) that are ~1:1 pegged to APT
    -- Note: This assumes LSTs maintain peg; actual prices may vary slightly during depegs
    apt_pegged_tokens AS (
        SELECT token_address FROM (VALUES
            ('0xa259be733b6a759909f92815927fa213904df6540519568692caf0b068fe8e62'),  -- AMAPT (Hyperion wrapped amAPT)
            ('0xaef6a8c3182e076db72d64324617114cacf9a52f28325edc10b483f7f05da0e7')   -- TRUAPT (TruFin Staked APT)
        ) AS t(token_address)
    ),

    -- Calculate pool TVL
    -- Use APT price fallback for APT-pegged tokens (liquid staking derivatives)
    -- Sum both sides where prices are available (matches DeFiLlama methodology)
    pool_tvl AS (
        SELECT
            p.date,
            p.pool_address,
            (p.reserve_a_raw / POWER(10, COALESCE(da.decimals, 8))) * COALESCE(
                pa.price,
                CASE WHEN LOWER(p.token_a) IN (SELECT token_address FROM apt_pegged_tokens) THEN apt_price.price ELSE 0 END
            ) AS value_a,
            (p.reserve_b_raw / POWER(10, COALESCE(db.decimals, 8))) * COALESCE(
                pb.price,
                CASE WHEN LOWER(p.token_b) IN (SELECT token_address FROM apt_pegged_tokens) THEN apt_price.price ELSE 0 END
            ) AS value_b
        FROM daily_pools p
        LEFT JOIN token_decimals da ON LOWER(p.token_a) = da.token_address
        LEFT JOIN token_decimals db ON LOWER(p.token_b) = db.token_address
        LEFT JOIN prices pa ON p.date = pa.date AND LOWER(p.token_a) = pa.token_address
        LEFT JOIN prices pb ON p.date = pb.date AND LOWER(p.token_b) = pb.token_address
        LEFT JOIN apt_prices apt_price ON p.date = apt_price.date
        WHERE p.date >= (SELECT cutover_date FROM scraper_start)
    ),

    -- Aggregate scraper TVL
    -- Sum both sides where prices are available (no doubling)
    scraper_tvl AS (
        SELECT
            date,
            SUM(value_a + value_b) AS tvl
        FROM pool_tvl
        GROUP BY 1
    ),

    -- Combined TVL
    combined AS (
        SELECT date, tvl FROM defillama_historical
        UNION ALL
        SELECT date, tvl FROM scraper_tvl
    )

SELECT
    date,
    tvl
FROM combined
WHERE date < CURRENT_DATE()
ORDER BY date
