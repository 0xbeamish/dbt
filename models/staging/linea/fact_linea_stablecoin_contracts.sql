{{ config(materialized="table") }}
select symbol, contract_address, num_decimals, coingecko_id, initial_supply
from
    (
        values
            ('USDC', '0x176211869cA2b568f2A7D4EE941E073a821EE1ff', 6, 'usd-coin', 0)
            , ('USDT', '0xA219439258ca9da29E9Cc4cE5596924745e12B93', 6, 'tether', 0)
            , ('mUSD', '0xacA92E438df0B2401fF60dA7E4337B687a2435DA', 6, 'metamask-usd', 0)
    ) as results(symbol, contract_address, num_decimals, coingecko_id, initial_supply)
