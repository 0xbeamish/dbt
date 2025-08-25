{{
    config(
        materialized='table',
        snowflake_warehouse='BONK'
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
        date,
        count(distinct swapper) as launchpad_dau,
        count(distinct tx_id)   as launchpad_txns,
        sum(amount_usd)         as launchpad_volume,
        count(distinct token_in) + count(distinct token_out) as unique_tokens_traded
    from {{ ref('fact_bonk_swaps') }}
    group by 1
),
bonk_fees as (
    select 
        date,
        bonk_fees as launchpad_fees
    from {{ ref('fact_bonk_fees') }}
),
fallback_tokens_created as (
    SELECT 
      f.block_timestamp::date as date,
      COUNT(*) as fallback_tokens_created_per_day
    FROM solana_flipside.core.fact_events f,
         LATERAL FLATTEN(input => PARSE_JSON(f.inner_instruction):instructions) instr,
         LATERAL FLATTEN(input => PARSE_JSON(f.instruction):accounts) acc
    WHERE f.program_id = 'LanMV9sAd7wArD4vJFi2qDdfnVhFxYSUg6eADduJ3uj'
      AND PARSE_JSON(f.inner_instruction):index::int = 2
      AND instr.value:programId::string = 'TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA'
      AND instr.value:parsed:type::string IN ('initializeMint2','initialize_v2')
      AND acc.value::string IN (
        'FfYek5vEz23cMkWsdJwG2oa6EphsvXSHrGpdALN4g6W1',
        'BuM6KDpWiTcxvrpXywWFiw45R2RNH8WURdvqoTDV1BW4'
      )
    GROUP BY 1
),
date_spine AS (
  SELECT date
  FROM {{ ref('dim_date_spine') }}
  WHERE date BETWEEN DATE '2025-04-20' AND TO_DATE(SYSDATE()) - 1
)

select
    d.date,
    coalesce(tc.unique_tokens_created_per_day, ftc.fallback_tokens_created_per_day) as unique_tokens_created_per_day,
    lm.launchpad_dau,
    lm.launchpad_volume,
    lm.launchpad_txns,
    bf.launchpad_fees,
    lm.unique_tokens_traded,
    lm.launchpad_volume / nullif(lm.launchpad_txns, 0) as avg_swap_size_usd,
    bf.launchpad_fees / nullif(lm.launchpad_volume, 0) as fee_to_volume_ratio
from date_spine d
left join tokens_created tc
    on d.date = tc.date
left join launchpad_metrics lm
    on d.date = lm.date
left join bonk_fees bf
    on d.date = bf.date
left join fallback_tokens_created ftc
    on d.date = ftc.date
order by d.date

