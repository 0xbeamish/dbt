{{ config(materialized="table") }}
select symbol, contract_address, num_decimals, coingecko_id, initial_supply
from
    (
        values
            ('USDC', 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v', 6, 'usd-coin', 113000000),
            ('USDT', 'Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB', 6, 'tether', 0),
            ('EURC', 'HzwqbKZw8HxMN6bF2yFZNrht3c2iXXzpKcFu7uBEDKtr', 6, 'euro-coin', 0),
            ('PYUSD', '2b1kV6DkPAnxd5ixfnxCpjxmKwqjjaYmCZfHsFu24GXo', 6, 'paypal-usd', 0),
            ('USDS', 'USDSwr9ApdHk5bvJKMjzff41FfuX8bSxdKcR81vTwcA', 6, 'usds', 0),
            ('USDe', 'DEkqHyPN7GMRJ5cArtQFAWefqbZb33Hyf6s5iCwjEonT', 9, 'ethena-usde', 0),
            ('FDUSD', '9zNQRsGLjNKwCUU5Gq5LR8beUCPzQMVMqKAi3SSZh54u', 6, 'first-digital-usd', 0),
            ('USDY', 'A1KLoBrKBde8Ty9qtNQUtq3C2ortoC3u7twggz7sEto6', 6, 'ondo-us-dollar-yield', 0),
            ('USD*', 'BenJy1n3WTx9mTjEvy63e8Q1j4RqUc6E4VBMz3ir4Wo6', 6, 'perena-usd', 0), -- coingecko id is a placeholder until updated
            ('AUSD', 'AUSD1jCcCyPLybk1YnvPWsHQSrZ46dxwoMniN4N2UEB9', 6, 'agora-dollar', 0),
            ('sUSD', 'susdabGDNbhrnCa6ncrYo81u4s9GM8ecK2UwMyZiq4X', 6, 'solayer-usd', 0),
            ('USDG', '2u1tszSeqZ3qBWF3uNGPFc8TzMk2tdiwknnRMWGWjGWH', 6, 'global-dollar', 0),
            ('BUIDL', 'GyWgeqpy5GueU2YbkE8xqUeVEokCMMCEeUrfbtMw6phr', 6, 'blackrock-usd-institutional-digital-liquidity-fund', 0),
            ('GYEN', 'Crn4x1Y2HUKko7ox2EZMT6N2t2ZyH7eKtwkBGVnhEq1g', 6, 'gyen', 0),
            ('BRZ', 'FtgGSFADXBtroxq8VCausXRr2of47QBf5AS1NtZCu4GD', 4, 'brz', 0),
            ('EUROe', '2VhjJ9WxaGC3EZFwJG9BDUs9KxKCAjQY4vgd1qxgYWVg', 6, 'euroe-stablecoin', 0),
            ('IDRX', 'idrxTdNftk6tYedPv2M7tCFHBVCpk5rkiNRd8yUArhr', 2, 'idrx', 0),
            ('cNGN', '52GzcLDMfBveMRnWXKX7U3Pa5Lf7QLkWWvsJRDjWDBSk', 2, 'celo-nigerian-naira', 0),
            ('ZARP', 'dngKhBQM3BGvsDHKhrLnjvRKfY5Q7gEnYGToj9Lk8rk', 6, 'zarp-stablecoin', 0),
            ('TRYB', 'A94X2fRy3wydNShU4dRaDyap2UuoeWJGWyATtyp61WZf', 6, 'bilira', 0),
            ('MXNe', '6zYgzrT7X2wi9a9NeMtUvUWLLmf2a8vBsbYkocYdB9wa', 9, 'real-mxn', 0),
            ('VGBP', '5H4voZhzySsVvwVYDAKku8MZGuYBC7cXaBKDPW4YHWW1', 9, 'vnx-british-pound', 0),
            ('VCHF', 'AhhdRu5YZdjVkKR3wbnUDaymVQL2ucjMQ63sZ3LFHsch', 9, 'vnx-swiss-franc', 0),
            ('USD1', 'USD1ttGY1N17NEEHLmELoaybftRBUSErhqYiQzvEmuB', 6, 'usd1-wlfi', 0),
            ('USX', '6FrrzDk5mQARGc1TDYoyVnSyRdds1t4PbtohCD6p3tgG', 6, 'usx', 0),
            ('USYC', '7LWanZteUKtvFjv4MHYgKXXdAuCQYFPJysL9pxxdRQGn', 6, 'hashnote-usyc', 0),
            ('CASH', 'CASHx9KJUStyftLFWGvEVf59SGeG9sh5FfcnZMVPCASH', 6, 'cash-4', 0), 
            ('BENJI', '5Tu84fKBpe9vfXeotjvfvWdWbAjy3hqsExvuHgFqFxA1', 9, 'franklin-templeton-benji', 0), 
            ('OUSG', 'i7u4r16TcsJTgq1kAG8opmVZyVnAKBwLKu6ZPMwzxNc', 6, 'ousg', 0), 
            ('VBILL', '34mJztT9am2jybSukvjNqRjgJBZqHJsHnivArx1P4xy1', 6, 'vaneck-treasury-fund', 0), 
            ('jupUSD', 'JuprjznTrTSp2UFa3ZBUFgwdAmtZCq4MQCwysN55USD', 6, 'jupusd', 0),
            ('EURCV', 'DghpMkatCiUsofbTmid3M3kAbDTPqDwKiYHnudXeGG52', 2, 'societe-generale-forge-eurcv', 0),
            ('USDP', 'HVbpJAQGNpkgBaYBZQBR1t7yFdvaYVp2vCQQfKKEN4tM', 6, 'paxos-standard', 0),
            ('USDCV', '8smindLdDuySY6i2bStQX9o8DVhALCXCMbNxD98unx35', 2, 'usd-coinvertible', 0),
            ('SBC', 'DBAzBUXaLj1qANCseUPZz4sp9F8d2sc78C4vKjhbTGMA', 9, 'stable-coin-2', 0),
            ('USDtb', '5hVfCMHKKcb4rcB9BLYkM3ZRkvvyjaUU1LVcSAQyASbS', 9, 'usdtb', 0)
    ) as results(symbol, contract_address, num_decimals, coingecko_id, initial_supply)
