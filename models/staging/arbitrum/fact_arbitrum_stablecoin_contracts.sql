{{ config(materialized="table") }}
select symbol, contract_address, num_decimals, coingecko_id, initial_supply
from
    (
        values
            ('USDC', '0xaf88d065e77c8cc2239327c5edb3a432268e5831', 6, 'usd-coin', 0),
            ('DAI', '0xDA10009cBd5D07dd0CeCc66161FC93D7c9000da1', 18, 'dai', 0),
            (
                'USDC',
                '0xFF970A61A04b1cA14834A43f5dE4533eBDDB5CC8',
                6,
                'usd-coin-ethereum-bridged',
                0
            ),
            ('USDT', '0xFd086bC7CD5C481DCC9C85ebE478A1C0b69FCbb9', 6, 'tether', 0),
            ('USDY', '0x35e050d3C0eC2d29D269a8EcEa763a183bDF9A9D', 18, 'ondo-us-dollar-yield', 0),
            ('USD0', '0x35f1c5cb7fb977e669fd244c567da99d8a3a6850', 18, 'usual-usd', 0),
            ('USDX', '0xf3527ef8dE265eAa3716FB312c12847bFBA66Cef', 18, 'usdx-money-usdx', 0),
            ('TUSD', '0x4D15a3A2286D883AF0AA1B3f21367843FAc63E07', 18, 'true-usd', 0),
            ('FRAX', '0x17fc002b466eec40dae837fc4be5c67993ddbd6f', 18, 'frax', 0),
            ('GHO', '0x7dfF72693f6A4149b17e7C6314655f6A9F7c8B33', 18, 'gho', 0),
            ('DOLA', '0x6a7661795c374c0bfc635934efaddff3a7ee23b6', 18, 'dola-usd', 0),
            ('crvUSD', '0x498bf2b1e120fed3ad3d42ea2165e9b73f99c1e5', 18, 'crvusd', 0),
            ('USDD', '0x680447595e8b7b3Aa1B43beB9f6098C79ac2Ab3f', 18, 'usdd', 0),
            ('S_USD', '0xa970af1a584579b618be4d69ad6f73459d112f95', 18, 'nusd', 0),
            ('MIM', '0xfea7a6a0b346362bf88a9e4a88416b77a57d6c2a', 18, 'magic-internet-money-arbitrum', 0),
            ('BUIDL', '0xA6525Ae43eDCd03dC08E775774dCAbd3bb925872', 6, 'blackrock-usd-institutional-digital-liquidity-fund', 0),
            ('PYUSD', '0x46850aD61C2B7d64d08c9C754F45254596696984', 6, 'paypal-usd', 0),
            ('USDai', '0x0A1a1A107E45b7Ced86833863f482BC5f4ed82EF', 18, 'usdai', 0), 
            ('WTGXX', '0xfeb26f0943c3885b2cb85a9f933975356c81c33d', 18, 'fake-wtgxx', 0), 
            ('BENJI', '0xb9e4765bce2609bc1949592059b17ea72fee6c6a', 18, 'franklin-templeton-benji', 0),
            ('JTRSY', '0x8c213ee79581Ff4984583C6a801e5263418C4b86', 6, 'janus-henderson-anemoy-treasury-fund', 0),
            ('reUSD', '0x76ce01f0ef25aa66cc5f1e546a005e4a63b25609', 18, 're-protocol-reusd', 0),
            ('SBC', '0xfdcc3dd6671eab0709a4c0f3f53de9a333d80798', 18, 'stable-coin-2', 0),
            ('USDGLO', '0x4f604735c1cf31399c6e711d5962b2b3e0225ad3', 18, 'glo-dollar', 0),
            ('PGOLD', '0x3e76bb02286bfeaa89dd35f11253f2cbce634f91', 18, 'pleasing-gold', 0),
            ('XAUT0', '0x40461291347e1eCbb09499F3371d3f17f10d7159', 6, 'tether-gold', 0)
    ) as results(symbol, contract_address, num_decimals, coingecko_id, initial_supply)
