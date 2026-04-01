{{
    config(
        materialized="table",
        snowflake_warehouse="defillama",
        database="defillama",
        schema="core",
        alias="ez_defillama_metrics_by_chains",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with defillama_data as (
    select
        date,
        defillama_chain_name as chain,
        dex_volumes,
        tvl
    from {{ref("agg_defillama_chain_fees_rev_tvl_dex_vol")}}
    where date is not null
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'defillama_data'
        ], column_name='chain'
    ) }}
)

select
    date_spine.date,
    date_spine.chain,
    defillama_data.dex_volumes,
    defillama_data.tvl
from date_spine
left join defillama_data using (date, chain)