{{ config(materialized="table", snowflake_warehouse='RIPPLE') }}
select symbol, contract_address, num_decimals, coingecko_id, initial_supply
from
    (
        values
            ('RLUSD', 'rMxCKbEDwqr76QuheSUMdEGf4B9xJ8m5De', 0, 'ripple-usd', 0),
            ('USDC', 'rGm7WCVp9gb4jZHWTEtGUr4dd74z2XuWhE', 0, 'usd-coin', 0), 
            ('OUSG', 'rHuiXXjHLpMP8ZE9sSQU5aADQVWDwv6h5p', 0, 'ousg', 0),
            ('USDB', 'rB3y9EPnq1ZrZP3aXgfyfdXQThzdXMrLMc', 0, 'usdb', 0),
            ('BBRL', 'rH5CJsqvNqZGxrMyGaqLEoMWRYcVTAPZMt', 0, 'placeholder-bbrl', 0)
    ) as results(symbol, contract_address, num_decimals, coingecko_id, initial_supply)
