{{ config(
    alias='vw_current_balances',
    materialized='view',
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    group='stellar_core'
) }}

{# GOLD.STELLAR.VW_CURRENT_BALANCES — current balance per
   (chain, address, contract): the most recent row from
   fact_stellar_address_balances.

   Mirrors vw_evm_current_balances exactly: QUALIFY ROW_NUMBER OVER
   (PARTITION BY artemis_chain_id, address, contract_address ORDER BY
   block_date DESC) = 1 over vw_stellar_address_balances_enriched.

   Use for: wallet portfolio queries, current holder counts, API
   endpoints that need "what does this address hold right now?".

   Pricing note: balance_usd uses the price from the LAST ACTIVITY
   DATE, not today's price. For mark-to-market (current prices), join
   vw_coingecko_daily_token_observations_by_chain at the target date
   separately. Same caveat as EVM. #}

select *
from {{ ref('vw_stellar_address_balances_enriched') }}
qualify row_number() over (
    partition by artemis_chain_id, address, contract_address
    order by block_date desc
) = 1
