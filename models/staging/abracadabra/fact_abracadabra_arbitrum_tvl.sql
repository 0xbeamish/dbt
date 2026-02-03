{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        snowflake_warehouse="ARBITRUM_TVL_WH",
    )
}}

-- Abracadabra Arbitrum TVL
--
-- BentoBox contracts:
--   0x74c764D41B77DBbb4fe771daB1939B00b146894A (BentoBox V1)
--   0x7c8fef8ea9b1fe46a7689bfb8149341c90431d38 (DegenBox)
--
-- Collateral tokens from market.json (marketContract: lockedToken):
--   0x5698135CA439f21a57bDdbe8b582C62f090406D5: 0x3477Df28ce70Cecf61fFfa7a95be4BEC3B3c7e75
--   0x726413d7402fF180609d0EBc79506df8633701B1: 0x85667409a723684Fe1e57Dd1ABDe8D88C2f54214
--   0xC89958B03A55B5de2221aCB25B58B89A000215E6: 0x82aF49447D8a07e3bd95BD0d56f35241523fBab1 (WETH)
--   0x4F9737E994da9811B8830775Fd73E2F1C8e40741: 0xC25cEf6061Cf5dE5eb761b50E4743c1F5D7E5407
--   0xD7659D913430945600dfe875434B6d80646d552A: 0x47c031236e19d024b42f8AE6780E44A573170703
--   0x2b02bBeAb8eCAb792d3F4DDA7a76f63Aa21934FA: 0x70d95587d40A2caf56bd97485aB3Eec10Bee6336
--   0x7962ACFcfc2ccEBC810045391D60040F635404fb: 0x09400D9DB990D5ed3f35D7be61DfAEB900Af03C9
--   0x66805F6e719d7e67D46e8b2501C1237980996C6a: 0x7f1fa204bb700853D36994DA19F830b6Ad18455C
--   0x49De724D7125641F56312EBBcbf48Ef107c8FA57: 0x2f2a2543B76A4166549F7aaB2e75Bef0aefC5B0f (WBTC)
--   0x780db9770dDc236fd659A39430A8a7cC07D0C320: 0x82aF49447D8a07e3bd95BD0d56f35241523fBab1 (WETH)
--   0x6B04C535C852AD19345571247ee12B5BF23dAcB6: 0x6985884C4392D348587B19cb9eAAf157F13271cd
--   0xFCE0b2fe7d7d5057C82A896e4D8EC0e4b813f71f: 0x58538e6A46E07434d7E7375Bc268D3cb839C0133
--   0x9fF8b4C842e4a95dAB5089781427c836DAE94831: 0x7C11F78Ce78768518D743E81Fdfa2F860C6b9A77
--   0x625Fe79547828b1B54467E5Ed822a9A8a074bD61: 0x450bb6774Dd8a756274E0ab4107953259d2ac541
--
-- Underlying token mapping:
--   0x3477Df28ce70Cecf61fFfa7a95be4BEC3B3c7e75 -> 0x5402B5F40310bDED796c7D0F3FF6683f5C0cFfdf

with collateral_tokens as (
    -- Unique collateral tokens used by Abracadabra markets on Arbitrum
    select lower(token) as locked_token, lower(coalesce(underlying, token)) as price_token from (
        values
            ('0x3477Df28ce70Cecf61fFfa7a95be4BEC3B3c7e75', '0x5402B5F40310bDED796c7D0F3FF6683f5C0cFfdf'),
            ('0x85667409a723684Fe1e57Dd1ABDe8D88C2f54214', null),
            ('0x82aF49447D8a07e3bd95BD0d56f35241523fBab1', null),  -- WETH
            ('0xC25cEf6061Cf5dE5eb761b50E4743c1F5D7E5407', null),
            ('0x47c031236e19d024b42f8AE6780E44A573170703', null),
            ('0x70d95587d40A2caf56bd97485aB3Eec10Bee6336', null),
            ('0x09400D9DB990D5ed3f35D7be61DfAEB900Af03C9', null),
            ('0x7f1fa204bb700853D36994DA19F830b6Ad18455C', null),
            ('0x2f2a2543B76A4166549F7aaB2e75Bef0aefC5B0f', null),  -- WBTC
            ('0x6985884C4392D348587B19cb9eAAf157F13271cd', null),
            ('0x58538e6A46E07434d7E7375Bc268D3cb839C0133', null),
            ('0x7C11F78Ce78768518D743E81Fdfa2F860C6b9A77', null),
            ('0x450bb6774Dd8a756274E0ab4107953259d2ac541', null)
    ) as t(token, underlying)
),

bentobox_addresses as (
    select lower(address) as address from (
        values
            ('0x74c764D41B77DBbb4fe771daB1939B00b146894A'),
            ('0x7c8fef8ea9b1fe46a7689bfb8149341c90431d38')
    ) as t(address)
),

token_metadata as (
    select
        lower(contract_address) as contract_address,
        decimals
    from {{ ref("dim_coingecko_token_map") }}
    where chain = 'arbitrum'
),

prices as (
    select
        date_trunc('day', hour)::date as date,
        lower(token_address) as contract_address,
        symbol,
        avg(price) as price
    from {{ source('ARBITRUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    group by 1, 2, 3
),

daily_balances as (
    select
        block_timestamp::date as date,
        lower(ab.address) as address,
        lower(ab.contract_address) as contract_address,
        ct.price_token,
        ab.balance_token as balance_raw
    from {{ ref("fact_arbitrum_address_balances_by_token") }} ab
    inner join bentobox_addresses bb
        on lower(ab.address) = bb.address
    inner join collateral_tokens ct
        on lower(ab.contract_address) = ct.locked_token
    where block_timestamp < current_date()
    {% if is_incremental() %}
        and block_timestamp > (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
    qualify row_number() over (
        partition by block_timestamp::date, ab.address, ab.contract_address
        order by block_timestamp desc
    ) = 1
),

tvl as (
    select
        b.date,
        b.address,
        b.contract_address,
        coalesce(p.symbol,
            case
                when b.contract_address = '0xfd086bc7cd5c481dcc9c85ebe478a1c0b69fcbb9' then 'USDT'
                when b.contract_address = '0xff970a61a04b1ca14834a43f5de4533ebddb5cc8' then 'USDC'
                when b.contract_address = '0x82af49447d8a07e3bd95bd0d56f35241523fbab1' then 'WETH'
                when b.contract_address = '0x2f2a2543b76a4166549f7aab2e75bef0aefc5b0f' then 'WBTC'
                else null
            end
        ) as symbol,
        b.balance_raw,
        b.balance_raw / pow(10, coalesce(tm.decimals, 18)) as balance_native,
        coalesce(p.price,
            case
                -- Default stablecoins to $1
                when b.contract_address in ('0xfd086bc7cd5c481dcc9c85ebe478a1c0b69fcbb9', '0xff970a61a04b1ca14834a43f5de4533ebddb5cc8') then 1
                else null
            end
        ) as price,
        (b.balance_raw / pow(10, coalesce(tm.decimals, 18))) * coalesce(p.price,
            case
                when b.contract_address in ('0xfd086bc7cd5c481dcc9c85ebe478a1c0b69fcbb9', '0xff970a61a04b1ca14834a43f5de4533ebddb5cc8') then 1
                else null
            end
        ) as balance_usd
    from daily_balances b
    left join prices p
        on b.date = p.date
        and b.price_token = p.contract_address
    left join token_metadata tm
        on b.contract_address = tm.contract_address
)

select
    date,
    address,
    contract_address,
    symbol,
    balance_raw,
    balance_native,
    price,
    balance_usd,
    'abracadabra' as protocol,
    'arbitrum' as chain,
    date || '-' || address || '-' || contract_address as unique_id
from tvl
where date < current_date()
