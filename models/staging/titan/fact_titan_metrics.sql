{{
    config(
        materialized="incremental",
        unique_key=["date","swap_program", "token"],
        snowflake_warehouse="TITAN",
    )
}}


WITH titan AS (
    SELECT 
        tx_id,
        block_timestamp::date AS date,
        signers
    FROM {{ source('SOLANA_FLIPSIDE', 'fact_events') }}
    WHERE lower(program_id) = lower('T1TANpTeScyeqVzzgNViGDNrkQ6qHz9KrSBS4aNXvGT')
    {% if is_incremental() %}
        and block_timestamp::date > (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
),
titan_signers AS (
    SELECT
        t.tx_id,
        t.date,                         
        TRIM(s.value::string) AS signer
    FROM titan t,
         LATERAL FLATTEN(input => t.signers) s
),
swaps AS (
    SELECT 
        block_timestamp::date AS date, 
        tx_id, 
        swap_program,
        COALESCE(SWAP_FROM_SYMBOL, SWAP_TO_SYMBOL) as token,
        COALESCE(swap_from_amount_usd, swap_to_amount_usd) AS amount
    FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
    {% if is_incremental() %}
        where block_timestamp::date > (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)
SELECT
    s.date,
    s.swap_program,
    s.token,
    COUNT(DISTINCT ts.signer) AS dau,
    SUM(s.amount) AS volume,
    COUNT(DISTINCT s.tx_id) AS txns
FROM swaps s
JOIN titan_signers ts
  ON s.tx_id = ts.tx_id
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3