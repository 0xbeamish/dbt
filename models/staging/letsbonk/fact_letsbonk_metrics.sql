{{
    config(
        materialized='incremental',
        unique_key='date',
        snowflake_warehouse='LETSBONK',
    )
}}


with tokens_created as (
    select 
        date_trunc('day', block_timestamp) as date,
        count(distinct mint_address) as unique_tokens_created_per_day
    from {{ ref('fact_bonk_coins_minted') }}
    group by 1
),
launchpad_metrics as (
    select 
        date
        , count(distinct swapper) as launchpad_dau
        , count(distinct tx_id) as launchpad_txns
        , sum(amount_usd) as launchpad_volume
        , count(distinct token_in) + count(distinct token_out) as unique_tokens_traded
    from {{ ref('fact_bonk_swaps') }}
    group by 1
),
bonk_fees as (
    select 
        date
        , bonk_fees as launchpad_fees
    from {{ ref('fact_bonk_fees') }}
),
migrated_tokens AS (
  SELECT
    DATE_TRUNC('day', BLOCK_TIMESTAMP) AS migration_day,
    decoded_instruction:accounts[1]:"pubkey"::string AS mint_address
  FROM {{ source('SOLANA_FLIPSIDE', 'fact_decoded_instructions') }}
  WHERE decoded_instruction:accounts[3]:"pubkey"::string = 'FfYek5vEz23cMkWsdJwG2oa6EphsvXSHrGpdALN4g6W1'
    AND decoded_instruction:name::string = 'migrate_to_cpswap'
),
daily_migrations AS (
  SELECT
    migration_day AS date,
    COUNT(DISTINCT mint_address) AS total_migrated
  FROM migrated_tokens
  GROUP BY migration_day
),
migration_metrics AS (
  SELECT
    t.date,
    COALESCE(t.unique_tokens_created_per_day, 0) AS total_launched,
    COALESCE(m.total_migrated, 0) AS total_migrated,
    ROUND(
      CASE 
        WHEN COALESCE(t.unique_tokens_created_per_day, 0) = 0 THEN 0 
        ELSE 100.0 * COALESCE(m.total_migrated, 0) / t.unique_tokens_created_per_day 
      END, 2
    ) AS migration_percent
  FROM tokens_created t
  LEFT JOIN daily_migrations m
    ON t.date = m.date
),
transfers AS (
  SELECT
    DATE_TRUNC('day', t.BLOCK_TIMESTAMP) AS day,
    DATE_TRUNC('hour', t.BLOCK_TIMESTAMP) AS hour,
    t.AMOUNT,
    t.MINT
  FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} t
  WHERE t.MINT = 'DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263'
    AND t.TX_TO = '6QyD4vG1GNdZWyFBtSUNxvLszm2kxqgH1DtYTE8WZgs1'
),

joined_with_prices AS (
  SELECT
    tr.day,
    tr.AMOUNT as amount,
    pr.PRICE
  FROM transfers tr
  LEFT JOIN {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }} pr
    ON pr.TOKEN_ADDRESS = tr.MINT
    AND pr.HOUR = tr.hour
    AND pr.BLOCKCHAIN = 'solana'
),

daily_buybacks AS (
  SELECT
    day AS date,
    SUM(amount) AS total_inflow_tokens,
    SUM(amount * price) AS total_inflow_usd,
    SUM(SUM(amount)) OVER (ORDER BY day) AS cumulative_inflow_tokens,
    SUM(SUM(amount * price)) OVER (ORDER BY day) AS cumulative_inflow_usd
  FROM joined_with_prices
  GROUP BY day
),

minted_tokens AS (
  SELECT
    launch_date AS launch_day,
    mint_address AS MINT_ADDRESS,
    total_supply AS TOTAL_SUPPLY,
    decimals AS DECIMALS
  FROM {{ ref('fact_bonk_coins_minted') }}
),

prices_by_day AS (
  SELECT
    DATE_TRUNC('day', HOUR) AS price_day,
    TOKEN_ADDRESS,
    AVG(PRICE) AS daily_price
  FROM {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
  WHERE BLOCKCHAIN = 'solana'
  GROUP BY 1, 2
),

fdmc_per_day_per_token AS (
  SELECT
    p.price_day,
    (m.TOTAL_SUPPLY / POWER(10, m.DECIMALS)) * COALESCE(p.daily_price, 0) AS fdmc
  FROM minted_tokens m
  JOIN prices_by_day p
    ON m.MINT_ADDRESS = p.TOKEN_ADDRESS
   AND p.price_day >= m.launch_day
),

daily_fdmc AS (
  SELECT
    price_day AS date,
    SUM(fdmc) AS aggregated_fdmc_usd
  FROM fdmc_per_day_per_token
  GROUP BY price_day
)

select 
    lm.date as date
    , 'letsbonk' as artemis_id

    , tc.unique_tokens_created_per_day
    , mm.total_migrated
    , mm.migration_percent
    , launchpad_dau
    , launchpad_volume
    , launchpad_txns
    , launchpad_fees
    , unique_tokens_traded
    , launchpad_volume / nullif(launchpad_txns, 0) as avg_swap_size_usd
    , launchpad_fees / nullif(launchpad_volume, 0) as fee_to_volume_ratio

    , coalesce(db.total_inflow_tokens, 0) as buybacks_native
    , coalesce(db.total_inflow_usd, 0) as buybacks
    , df.aggregated_fdmc_usd
from tokens_created tc
left join launchpad_metrics lm on tc.date = lm.date
left join bonk_fees bf on coalesce(tc.date, lm.date) = bf.date
left join migration_metrics mm on coalesce(tc.date, lm.date, bf.date) = mm.date
left join daily_buybacks db on coalesce(tc.date, lm.date, bf.date, mm.date) = db.date
left join daily_fdmc df on coalesce(tc.date, lm.date, bf.date, mm.date, db.date) = df.date
{% if is_incremental() %}
where coalesce(tc.date, lm.date, bf.date) >= dateadd(day, -3, to_date(sysdate()))
{% else %}
where coalesce(tc.date, lm.date, bf.date) >= '2025-04-20'
{% endif %}
