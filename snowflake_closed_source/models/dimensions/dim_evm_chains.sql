select chain
from
    (
        values
            ('arbitrum'),
            ('avalanche'),
            ('base'),
            ('bsc'),
            ('ethereum'),
            ('polygon'),
            ('optimism'),
            ('celo')
    ) as t(chain)
