-- Hardcoded values like Mantle since Dune traces lack input data needed for dynamic extraction
{{config(materialized="table", snowflake_warehouse='STARGATE_MD')}}
select token_messaging_address, stargate_implementation_pool, token_address, symbol, decimals, coingecko_id
from (
    values
        ('0x1502FA4be69d526124D453619276FacCab275d3D', '0x5c386d85b1b82fd9db681b9176c8a4248bb6345b', '0x160345fc359604fc6e70e3c5facbde5f7a9342d8', 'ETH', 18, 'ethereum')
        , ('0x1502FA4be69d526124D453619276FacCab275d3D', '0x45d417612e177672958dc0537c45a8f8d754ac2e', '0x3894085ef7ff0f0aedf52e2a2704928d1ec074f1', 'USDC', 6, 'usd-coin')
        , ('0x1502FA4be69d526124D453619276FacCab275d3D', '0x0db9afb4c33be43a0a0e396fd1383b4ea97ab10a', '0xb75d0b03c06a926e488e2659df1a861f860bd3d1', 'USDT', 6, 'tether')
) as t(token_messaging_address, stargate_implementation_pool, token_address, symbol, decimals, coingecko_id)
