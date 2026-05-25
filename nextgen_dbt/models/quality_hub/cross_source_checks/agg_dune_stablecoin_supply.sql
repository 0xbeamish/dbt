{{ config(
    alias="agg_dune_stablecoin_supply",
    materialized="table",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "cross_source_checks"]
) }}

{#
    Dune-derived daily stablecoin supply per (chain, contract, date) on Ethereum,
    serving as an independent cross-check source for the
    `/migration-validation/supply` deep-dive on the Quality Hub.

    Supply derivation — two complementary deltas, UNION'd then cumsumed:

    1. STANDARD (zero-address Transfer events). Works for every token that emits
       Transfer(0x0, holder) on mint and Transfer(holder, 0x0) on burn — the
       OpenZeppelin / ERC20 convention. Captures USDC, DAI, USDe, PYUSD, GHO,
       and the long tail of newer stablecoins.

    2. TREASURY (custom Issue/Redeem events). Captures tokens whose contracts
       predate the modern ERC20 mint/burn convention and emit custom events
       instead of zero-address Transfers. Implemented for Tether USDT today
       (Issue / Redeem); USDP / PAXG / GUSD with SupplyIncreased / SupplyDecreased
       are a follow-up — see `quality_hub#688` discussion thread.

       Tether USDT contract (0xdac17f958d2ee523a2206206994597c13d831ec7) emits:
         - Issue(uint256)  topic_0 = 0xcb8241adb0c3fdb35b70c24ce35c5eb0c17af7431c99f827d44a445ca624176a
         - Redeem(uint256) topic_0 = 0x702d5967f45f6513a38ffc42d6ba9bf230bd40e8f53b16363c7eb4fd2deb9a44

       Amount is a single uint256 in `data_hex` (after the `0x` prefix), 64 hex
       chars. Realistic USDT issuance fits in NUMBER(38,0) by taking the lower
       31 hex chars (≈ 124 bits). USDT decimals = 6.

    The mint/burn-only filter (zero-address OR Issue/Redeem) shrinks the all-time
    scan from billions of transfer rows to thousands per contract; the
    cumulative window function then runs over that thin slice.

    Universe pinned to the canonical `get_stablecoin_contracts('ethereum')`
    macro — same SCD2 dim that drives the parity-test contract scope and the
    sibling `vw_external_peg_stablecoin_supply` view.

    Materialization: full-rebuild `table`. Daily rebuild on the standard
    dbt schedule.

    Cross-ref:
      - Hub-side renderer: artemis-quality-hub/lib/hub/cross-source-checks/
      - Sibling external peg view: ./external_pegs/vw_external_peg_stablecoin_supply.sql
      - Dune sources: ./_dune_sources.yml
#}

{# USDT-specific constants. Each treasury-token added in a future PR appends to
   the usdt_treasury_deltas CTE pattern below. Kept inline (not as macros) to
   keep the model file self-contained for review. #}
{% set usdt_contract = '0xdac17f958d2ee523a2206206994597c13d831ec7' %}
{% set usdt_issue_topic = '0xcb8241adb0c3fdb35b70c24ce35c5eb0c17af7431c99f827d44a445ca624176a' %}
{% set usdt_redeem_topic = '0x702d5967f45f6513a38ffc42d6ba9bf230bd40e8f53b16363c7eb4fd2deb9a44' %}
{% set usdt_decimals = 6 %}

with universe as (
    {{ get_stablecoin_contracts('ethereum') }}
),

-- Standard mint/burn: Transfer(0x0, holder) and Transfer(holder, 0x0).
-- Captures the long tail of modern ERC20 stablecoins.
standard_mint_burn_daily as (
    select
        t.block_date,
        lower(t.contract_address_hex) as contract_address,
        max(t.symbol) as symbol,
        sum(
            case
                when lower(t.from_hex) = '0x0000000000000000000000000000000000000000' then t.amount
                when lower(t.to_hex)   = '0x0000000000000000000000000000000000000000' then -1 * t.amount
                else 0
            end
        ) as net_supply_delta,
        max(t.price_usd) as latest_price_usd
    from {{ source('dune_tokens', 'transfers') }} t
    inner join universe u
        on lower(t.contract_address_hex) = u.contract_address
    where t.blockchain = 'ethereum'
      and (
          lower(t.from_hex) = '0x0000000000000000000000000000000000000000'
          or lower(t.to_hex) = '0x0000000000000000000000000000000000000000'
      )
    group by 1, 2
),

-- USDT-specific Issue/Redeem deltas. Decoded from `data_hex` lower 31 chars
-- (NUMBER(38) safety margin; realistic issuance fits well under 2^124).
usdt_treasury_deltas as (
    select
        l.block_date,
        lower(l.contract_address_hex) as contract_address,
        cast('USDT' as varchar) as symbol,
        case
            when lower(l.topic0_hex) = '{{ usdt_issue_topic }}'
                then to_number(substr(l.data_hex, 36, 31), repeat('X', 31)) / power(10, {{ usdt_decimals }})
            when lower(l.topic0_hex) = '{{ usdt_redeem_topic }}'
                then -1 * to_number(substr(l.data_hex, 36, 31), repeat('X', 31)) / power(10, {{ usdt_decimals }})
        end as event_delta,
        cast(null as float) as latest_price_usd
    from {{ source('dune_ethereum', 'logs') }} l
    where lower(l.contract_address_hex) = '{{ usdt_contract }}'
      and lower(l.topic0_hex) in (
          '{{ usdt_issue_topic }}',
          '{{ usdt_redeem_topic }}'
      )
),

usdt_treasury_daily as (
    select
        block_date,
        contract_address,
        max(symbol) as symbol,
        sum(event_delta) as net_supply_delta,
        max(latest_price_usd) as latest_price_usd
    from usdt_treasury_deltas
    group by 1, 2
),

-- Union the two delta streams. For USDT the standard CTE contributes ~0 (Tether's
-- 16 burn-to-zero rows in the last 30d sum to 0 amount) and the treasury CTE
-- carries the real signal; for every other token only the standard CTE contributes.
all_deltas as (
    select * from standard_mint_burn_daily
    union all
    select * from usdt_treasury_daily
),

aggregated_daily as (
    select
        block_date,
        contract_address,
        max(symbol) as symbol,
        sum(net_supply_delta) as net_supply_delta,
        max(latest_price_usd) as latest_price_usd
    from all_deltas
    group by 1, 2
),

running as (
    select
        block_date,
        contract_address,
        symbol,
        sum(net_supply_delta) over (
            partition by contract_address
            order by block_date
            rows between unbounded preceding and current row
        ) as peg_supply_native,
        last_value(latest_price_usd) ignore nulls over (
            partition by contract_address
            order by block_date
            rows between unbounded preceding and current row
        ) as price_usd
    from aggregated_daily
)

select
    block_date,
    'ethereum'                                as chain,
    contract_address,
    symbol,
    'dune'                                    as source,
    peg_supply_native,
    price_usd,
    peg_supply_native * coalesce(price_usd, 1) as peg_supply_usd,
    current_timestamp                         as last_built_at
from running
order by contract_address, block_date
