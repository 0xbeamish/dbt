{{ config(materialized="table") }}
select symbol, contract_address, num_decimals, coingecko_id, initial_supply
from
    (
        values
            ('pathUSD', '0x20c0000000000000000000000000000000000000', 6, 'path-usd', 0) -- path-usd does not exist on coingecko; price mapped to usd-coin
            , ('FRXUSD', '0x20c0000000000000000000003554d28269e0f3c2', 6, 'frax-usd', 0)
            , ('EURC', '0x20c0000000000000000000001621e21f71cf12fb', 6, 'euro-coin', 0)
            , ('USDC', '0x20c000000000000000000000b9537d11c60e8b50', 6, 'usd-coin', 0)
    ) as results(symbol, contract_address, num_decimals, coingecko_id, initial_supply)
