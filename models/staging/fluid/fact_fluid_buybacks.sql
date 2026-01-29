{{
    config(
        materialized="incremental",
        snowflake_warehouse="FLUID",
        unique_key = "date"
    )
}}

/*
    FLUID Token Buybacks

    Tracks all FLUID token transfers to designated buyback destination addresses.
    Creates a complete date spine from the first buyback to present, with 0s for
    dates without buyback activity.

    Note: Does not filter on from_address - assumes all transfers to these destinations
    are legitimate buybacks (from various DEX routers/buyback execution contracts).
*/

WITH raw_buybacks AS (
    SELECT
        block_timestamp::date as date,
        sum(amount_native) as amount_native,
        sum(amount) as amount
    FROM {{ ref('fact_ethereum_token_transfers') }}
    WHERE contract_address = lower('0x6f40d4A6237C257fff2dB00FA0510DeEECd303eb') -- FLUID token
    AND to_address IN (
        lower('0x3e6FeBd2b195e1Ef3e8e3F4AABB6772aada32353'), -- Buyback destination 1
        lower('0x9Afb8C1798B93a8E04a18553eE65bAFa41a012F1')  -- Buyback destination 2
    )
    {% if is_incremental() %}
        AND block_timestamp > (select dateadd(day, -3, max(date)) from {{ this }})
    {% endif %}
    GROUP BY 1
),

date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE date >= (
        {% if is_incremental() %}
            SELECT dateadd(day, -3, max(date)) FROM {{ this }}
        {% else %}
            SELECT MIN(date) FROM raw_buybacks
        {% endif %}
    )
    AND date < to_date(sysdate())
)

SELECT
    ds.date,
    COALESCE(rb.amount_native, 0) as amount_native,
    COALESCE(rb.amount, 0) as amount
FROM date_spine ds
LEFT JOIN raw_buybacks rb USING (date)
