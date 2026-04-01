{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
        database="METEORA",
        schema="core",
        alias="ez_metrics_by_protocol",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with coins_minted as (
    SELECT
        block_timestamp::date as date,
        type as protocol,
        COUNT(distinct coins_minted_address) as coins_minted
    FROM {{ ref("fact_meteora_dbc_coins_minted") }}
    GROUP BY 1, 2
)
, graduated_tokens_by_protocol as (
    SELECT
        date,
        c.type as protocol,
        COUNT(DISTINCT migrated_token) as tokens_graduated
    FROM {{ ref("fact_meteora_dbc_tokens_graduated") }} tg
    LEFT JOIN {{ ref("fact_meteora_dbc_coins_minted") }} c
        ON  tg.migrated_token = c.coins_minted_address
    GROUP BY 1, 2
)
, combined_data as (
    SELECT
        date,
        protocol,
        coins_minted,
        tokens_graduated
    FROM coins_minted
    LEFT JOIN graduated_tokens_by_protocol using(date, protocol)
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['combined_data'], column_name='protocol') }}
)

select
    date_spine.date
    , date_spine.protocol
    , combined_data.coins_minted
    , combined_data.tokens_graduated
from date_spine
left join combined_data using (date, protocol)
