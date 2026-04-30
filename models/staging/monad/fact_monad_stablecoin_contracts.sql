{{ config(materialized="table", snowflake_warehouse='MONAD') }}
select symbol, contract_address, num_decimals, coingecko_id, initial_supply
from
    (
        values
            ('AUSD', '0x00000000eFE302BEAA2b3e6e1b18d08D69a9012a', 6, 'agora-dollar', 0)
            , ('AZND', '0x4917a5ec9fCb5e10f47CBB197aBe6aB63be81fE8', 18, 'mu-digital-aznd', 0)
            , ('LVUSD', '0xFD44B35139Ae53FFF7d8F2A9869c503D987f00d1', 18, NULL, 0)
            , ('USDC', '0x754704Bc059F8C67012fEd69BC8A327a5aafb603', 6, 'usd-coin', 0)
            , ('USDT0', '0xe7cd86e13AC4309349F30B3435a9d337750fC82D', 6, 'usdt0', 0)
            , ('suUSD', '0x8BF591Eae535f93a242D5A954d3Cde648b48A5A8', 18, NULL, 0)
    ) as results(symbol, contract_address, num_decimals, coingecko_id, initial_supply)
