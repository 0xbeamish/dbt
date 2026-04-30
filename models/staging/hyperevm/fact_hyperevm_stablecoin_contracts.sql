{{ config(materialized="table", snowflake_warehouse='HYPEREVM') }}
select symbol, contract_address, num_decimals, coingecko_id, initial_supply
from (
    select * from values
        ('USDT', '0xB8CE59FC3717ada4C02eaDF9682A9e934F625ebb', 6, 'tether', 0),
        ('USDC', '0x9ab96A4668456896d45c301Bc3A15Cee76AA7B8D', 6, 'usdc', 0),
        ('USDH', '0x111111a1a0667d36bd57c0a9f569b98057111111', 6, 'usdh-2', 0),
        ('USDC', '0xb88339CB7199b77E23DB6E890353E22632Ba630f', 6, 'usdc', 0),
        ('feUSD', '0x02c6a2fA58cC01A18B8D9E00eA48d65E4dF26c70', 18, 'felix-feusd', 0),
        ('USDe', '0x5d3a1Ff2b6BAb83b63cd9AD0787074081a52ef34', 18, 'ethena-usde', 0),
        ('USDXL', '0xca79db4B49f608eF54a5CB813FbEd3a6387bC645', 18, 'last-usd', 0),
        ('USDHL', '0xb50A96253aBDF803D85efcDce07Ad8becBc52BD5', 6, 'hyper-usd', 0),
        ('XAUT0', '0xf4d9235269a96aadafc9adae454a0618ebe37949', 6, 'tether-gold', 0)
    as results(symbol, contract_address, num_decimals, coingecko_id, initial_supply)
)