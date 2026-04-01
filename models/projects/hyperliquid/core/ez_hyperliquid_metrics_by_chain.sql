{{
    config(
        snowflake_warehouse="HYPERLIQUID",
        database="hyperliquid",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ai_agent_enabled", "production"]
    )
}}

with tvl_data as (
    select
        date
        , perp_tvl
        , spot_tvl
        , tvl as protocol_tvl  -- perp + spot
    from {{ ref("fact_hyperliquid_tvl") }}
)

select
    m.date
    , m.artemis_id
    , 'hyperevm' as chain
    , m.price
    , m.market_cap
    , m.fdmc
    , m.token_volume
    , t.perp_tvl
    , t.spot_tvl
    , m.chain_tvl
    , t.protocol_tvl as tvl  -- perps + spot only
    , m.dau
    , m.txns
    , m.fees
    , m.revenue
from {{ ref("ez_hyperliquid_metrics") }} m
left join tvl_data t on m.date = t.date
