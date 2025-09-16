{{ config(materialized="table") }}
select symbol, contract_address, num_decimals, coingecko_id, initial_supply
from
    (
        values
            ('USDT', '0xB8CE59FC3717ada4C02eaDF9682A9e934F625ebb', 6, 'tether', 0),
            ('USDC', '0x9ab96A4668456896d45c301Bc3A15Cee76AA7B8D', 6, 'usdc', 0),
            ('USDH', '0x111111a1a0667d36bd57c0a9f569b98057111111', 6, 'native-markets-usdh', 0), --Dummy CG ID 
            ('USDC', '0xb88339CB7199b77E23DB6E890353E22632Ba630f', 6, 'usdc', 0)
    ) as results(symbol, contract_address, num_decimals, coingecko_id, initial_supply)