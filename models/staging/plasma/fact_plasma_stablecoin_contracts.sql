{{ config(materialized="table", snowflake_warehouse='PLASMA') }}
select symbol, contract_address, num_decimals, coingecko_id, initial_supply
from
    (
        values
            ('USDT', '0xB8CE59FC3717ada4C02eaDF9682A9e934F625ebb', 6, 'tether', 0)
            , ('USDe', '0x5d3a1Ff2b6BAb83b63cd9AD0787074081a52ef34', 18, 'ethena-usde', 0)
            , ('syrupUSDT', '0xC4374775489CB9C56003BF2C9b12495fC64F0771', 6, 'syrupusdt', 0)
            , ('USDai', '0x0A1a1A107E45b7Ced86833863f482BC5f4ed82EF', 18, 'usdai', 0)
            , ('XAUT0', '0x1B64B9025EEbb9A6239575dF9Ea4b9Ac46D4d193', 6, 'tether-gold', 0)
    ) as results(symbol, contract_address, num_decimals, coingecko_id, initial_supply)
