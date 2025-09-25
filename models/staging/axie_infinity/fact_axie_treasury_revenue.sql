{{
    config(
        materialized="incremental",
        snowflake_warehouse="AXIE",
        unique_key=["date", "contract_address"],
    )
}}


with agg_revenue as (
    SELECT
        block_timestamp::date as date,
        contract_address,
        sum(amount_native) as revenue_native,
        sum(amount) as revenue
    FROM {{ ref("fact_ronin_token_transfers") }}
    WHERE to_address = '0x245db945c485b68fdc429e4f7085a1761aa4d45d' -- new tresaury address
    and from_address <> '0xa99cacd1427f493a95b585a5c7989a08c86a616b' -- old tresaury address
    and amount is not null
    {% if is_incremental() %}
    and block_timestamp >= (select max(date) from {{ this }})
    {% endif %}
    GROUP BY 1, 2
    UNION ALL
    SELECT
        block_timestamp::date as date,  
        contract_address,
        sum(amount_native) as revenue_native,
        sum(amount) as revenue
    FROM {{ ref("fact_ronin_token_transfers") }}
    WHERE to_address = '0xa99cacd1427f493a95b585a5c7989a08c86a616b' -- old tresaury address
    and amount is not null
    {% if is_incremental() %}
    and block_timestamp >= (select max(date) from {{ this }})
    {% endif %}
    GROUP BY 1, 2
)
SELECT
    date,
    contract_address,
    sum(revenue_native) as revenue_native,
    sum(revenue) as revenue
FROM agg_revenue
GROUP BY 1, 2