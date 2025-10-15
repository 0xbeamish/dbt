{{
    config(
        materialized="incremental",
        unique_key=["date", "chain"],
        snowflake_warehouse="UNISWAP_SM",
    )
}}

WITH trades as (
    SELECT 
        block_time,
        CASE 
            WHEN 
                blockchain = 'bnb'
            THEN 'bsc'
            WHEN 
                blockchain = 'avalanche_c'
            THEN 'avalanche'
        ELSE blockchain
        END as chain,
        MAKER_HEX as pool_id,
        taker_hex as user,
        tx_hash as tx_id,
        amount_usd as volume
    FROM 
    {{source("DUNE_DEX_VOLUMES", "trades")}} 
    where PROJECT = 'uniswap' 
    {% if is_incremental() %}
        and block_time >= dateadd(day, -3, to_date(sysdate()))
    {% else %}
        and block_time >= '2025-01-01'
    {% endif %}
    and version = 4
),
fees as (
    SELECT 
        chain,
        pool_id,
        fee
    FROM {{ ref("fact_uniswap_v4_pools_created") }}
    where fee < 100000
), 
daily_fees AS (
    SELECT 
        block_time::date as date,
        t.chain,
        COUNT(DISTINCT user) as dau,
        COUNT(DISTINCT tx_id) as txns,
        SUM(volume) as volume,
        SUM(volume * (f.fee / 1e6)) as fees
    FROM trades t
    LEFT JOIN fees f
        ON t.pool_id = f.pool_id
        AND t.chain = f.chain
    GROUP BY 1,2
)
SELECT 
    df.date,
    df.chain,
    dau,
    txns,
    volume,
    COALESCE(df.fees, u.fees) as fees
FROM daily_fees df
LEFT JOIN {{ ref("fact_uniswap_v4_unsupported_chains_fees") }} u
    ON u.date = df.date
    AND u.chain = df.chain