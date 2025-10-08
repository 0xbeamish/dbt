{{
    config(
        materialized="incremental",
        unique_key=["date", "symbol"],
        snowflake_warehouse="STABLECOIN_V2_LG"
    )
}}

{% set chain_list = ['ethereum', 'base', 'tron', 'solana', 'polygon', 'bsc', 'mantle', 'katana', 'avalanche'] %}

select date, symbol, sum(burners) as burners, sum(minters) as minters, sum(coalesce(mint_amount, 0)) as mint_amount, sum(coalesce(burn_amount, 0)) as burn_amount
from (
    {% for chain in chain_list %}
        select date, symbol, count(distinct from_address::string) as burners, count(distinct to_address::string) as minters, sum(case when is_mint then amount end) as mint_amount, sum(case when is_burn then amount end) as burn_amount
        from {{ ref("fact_" ~ chain ~ "_stablecoin_transfers") }}
        where (is_mint or is_burn) and date > '2024-01-01'
        {% if is_incremental() %}
            where date >= (select DATEADD('day', -3, max(date)) from {{ this }})
        {% endif %}
        group by 1, 2
       
        {% if not loop.last %} union all {% endif %}
    {% endfor %}
)
group by 1, 2 