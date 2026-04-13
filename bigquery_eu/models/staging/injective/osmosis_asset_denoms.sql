{{
    config(
        materialized="table",
    )
}}
-- Adding Ethena to `numia-data.osmosis.osmosis_asset_denoms``
select token_name, token_denom, token_symbol, coingecko_id, token_exponent
from {{ source("NUMIA_OSMOSIS", "osmosis_asset_denoms") }}

-- stINJ is missing `coingecko_id` in the Numia Table
where token_symbol != 'stINJ'

union all

select *
from
    unnest(
        [
            struct<
                token_name string,
                token_denom string,
                token_symbol string,
                coingecko_id string,
                token_exponent integer
            >('Ethena', 'usde', 'usde', 'ethena-usde', 18),
            -- Add mapping for weth
            (
                'Wrapped Ethereum',
                'ibc/EA1D43981D5C9A1C4AAEA9C23BB1D4FA126BA9BC7020A25E0AE4AA841EA25DC5',
                'weth',
                'weth',
                18
            ),
            -- Manually add stINJ record with correct `coingecko_id`
            (
                'Stride Staked INJ',
                'ibc/C04DFC9BCD893E57F2BEFE40F63EFD18D2768514DBD5F63ABD2FF7F48FC01D36',
                'stINJ',
                'stride-staked-injective',
                18
            )
        ]
    )
