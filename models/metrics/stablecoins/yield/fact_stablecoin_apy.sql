{{ config(materialized="table", snowflake_warehouse="STABLECOIN_APY_SMALL") }}

{% set protocol_list = ['raydium', 'kamino', 'save', 'orca', 'drift', 'vaults_fyi', 'pendle', 'morpho', 'susdf'
] %}

{% for protocol in protocol_list %}
    select
        timestamp,
        id,
        name,
        apy,
        borrow_apy,
        tvl,
        symbol,
        protocol,
        type,
        chain,
        link,
        tvl_score,
        daily_avg_apy_l7d
    from {{ ref("fact_" ~ protocol ~ "_stablecoin_apy") }}
    {% if not loop.last %}union all{% endif %}
{% endfor %}
