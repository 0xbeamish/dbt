{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date", "chain", "fraud_flag", "category_chain", "category", "token_address", "token_symbol", "facilitator_name"],
        snowflake_warehouse="X402_SM",
        cluster_by=["date", "chain"],
        on_schema_change="append_new_columns"
    )
}}

select
    date
    , chain
    , fraud_flag
    , category || ' (' || INITCAP(chain) || ')' as category_chain
    , category
    , token_address
    , token_symbol
    , facilitator_name
    , COUNT(DISTINCT tx_hash) as txns
    , SUM(amount_usd) as volume
    , COUNT(DISTINCT CASE WHEN fraud_flag = 0 THEN tx_hash END) AS real_txns
    , COUNT(DISTINCT CASE WHEN fraud_flag = 1 THEN tx_hash END) AS gamed_txns
    , SUM(CASE WHEN fraud_flag = 0 THEN amount_usd ELSE 0 END) AS real_volume
    , SUM(CASE WHEN fraud_flag = 1 THEN amount_usd ELSE 0 END) AS gamed_volume
from {{ ref('fact_x402_all_txns') }}
where 1=1
    {% if is_incremental() %}
        {# Reprocess last 3 days to catch upstream self-healing corrections #}
        AND date >= (select max(date) - interval '3 days' from {{ this }})
    {% endif %}
group by 1, 2, 3, 4, 5, 6, 7, 8
