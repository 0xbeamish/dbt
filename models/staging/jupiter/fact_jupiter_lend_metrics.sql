{{
    config(
        materialized="incremental",
        unique_key="date",
        snowflake_warehouse="JUPITER",
    )
}}

WIth native_bal AS (
    SELECT 
        block_timestamp::date AS date,
        contract_address,
        MAX(amount) AS balance
    FROM {{ ref("fact_solana_token_balances") }}
    WHERE lower(owner_address) = lower('7s1da8DduuBFqGra5bJBjpnvL5E9mGzCuMk1Qkh4or2Z')

    {% if is_incremental() %}
        AND block_timestamp > (select dateadd(day, -3, max(date)) from {{ this }})
    {% endif %}
    GROUP BY 1,2
),
bal_with_price AS (
    SELECT
        b.date,
        b.balance,
        p.price,
        b.balance * p.price AS balance_usd
    FROM native_bal b
    LEFT JOIN {{ source("SOLANA_FLIPSIDE_PRICE", "ez_prices_hourly")}} p
        ON LOWER(b.contract_address) = LOWER(p.token_address)
        AND DATE_TRUNC('hour', p.hour) = b.date
    {% if is_incremental() %}
        WHERE b.date > (select dateadd(day, -3, max(date)) from {{ this }})
    {% endif %}
),
tvl AS (
    SELECT
        date,
        SUM(balance_usd) AS balance_usd
    FROM bal_with_price
    GROUP BY 1
),
latest AS (
    SELECT
        extraction_date,
        source_json
    FROM {{ source("PROD_LANDING", "raw_jupiter_lend_data") }}
    QUALIFY ROW_NUMBER() OVER (ORDER BY extraction_date DESC) = 1
),
flattened AS (
    SELECT
        TRY_TO_DATE(f.value:"date"::string) as date,     
        TRY_TO_NUMBER(f.value:"total_supply_usd"::string)                AS total_supply_usd,
        TRY_TO_NUMBER(f.value:"active_borrow_usd"::string)           AS active_borrow_usd
    FROM latest l,
         LATERAL FLATTEN(input => PARSE_JSON(l.source_json)) f
)
SELECT 
    t.date,
    t.balance_usd as tvl,
    f.total_supply_usd as supply,
    f.active_borrow_usd as borrow
FROM tvl t
left join flattened f
    on t.date = f.date
