{{
    config(
        materialized="table",
        snowflake_warehouse="X402"
    )
}}

WITH latest_snapshot AS (
    SELECT 
        LOWER(name) as facilitator_name
        , LOWER(network) as chain
        , address as facilitator_address
    FROM {{ source('DLT_LANDING', 'raw_x402_facilitators') }}
    WHERE _dlt_load_id = (SELECT MAX(_dlt_load_id) FROM {{ source('DLT_LANDING', 'raw_x402_facilitators') }})
)
, watch_facilitators AS (
    SELECT 
        CASE 
            WHEN LOWER(name) ILIKE '%polygon%' THEN 'polygon labs'
            ELSE LOWER(name)
        END as facilitator_name
        , LOWER(network) as chain
        , address as facilitator_address
    FROM {{ source('DLT_LANDING_WATCH_FACILITATORS', 'raw_x402_watch_facilitators') }}
    WHERE _dlt_load_id = (SELECT MAX(_dlt_load_id) FROM {{ source('DLT_LANDING_WATCH_FACILITATORS', 'raw_x402_watch_facilitators') }})
)
,
manual_facilitators AS (
    SELECT
        LOWER(facilitator_name) AS facilitator_name
        , LOWER(chain) AS chain
        , facilitator_address
    FROM (
        SELECT *
        FROM VALUES
            (NULL, NULL, NULL)
            -- ('manual_facilitator','base','0x123...') -- try to add url of source where each facilitator was found in a comment
            -- Manual Polygon Labs facilitators sourced from https://dune.com/queries/6008146/9680789 and Polygon technical team
            , ('Polygon Labs','Polygon','0x29df60c005506AA325d7179F6e09eB4b4875dAde')
            , ('Polygon Labs','Polygon','0xF09A94831C18566781f70937f0996B96EfE691C8')
            , ('Polygon Labs','Polygon','0x42618f623Ec19beFf78dE9DbBFB653BfEaC05D09')
            , ('Polygon Labs','Polygon','0x3202643514D128FF0B4625D2682c0244CF58131c')
            , ('Polygon Labs','Polygon','0x11DA3fe5ADA6f5382Ebe972f14C3585DA4E65AeA')
            , ('Polygon Labs','Polygon','0x135DfE729F9bbd7F88181E1B708d7506fd499140')
            , ('Polygon Labs','Polygon','0xDcb0Ac359025dC0DB1e22e6d33F404e5c92A1564')
            , ('Polygon Labs','Polygon','0x99EFc08BB42282716fB59D221792f5207f714C9d')
            , ('Polygon Labs','Polygon','0xbE5115800247405f020197BF473eBFd085a2C635')
            , ('Polygon Labs','Polygon','0x5eAb3D78264Dab340340d6a37Ff0836464Ae5773')
            , ('Polygon Labs','Polygon','0xE5D4197eFd5D03E3f30cBf11C0fF63Eb95a0A656')
            , ('Polygon Labs','Polygon','0xfac8Edb989f1ba7F9dBb7A1233542D4e1fD6144F')
            , ('Polygon Labs','Polygon','0xaFdbfaCb5ed691bf0bCFA660901f299ce9775489')
            , ('Polygon Labs','Polygon','0x1e48Ed59a502D0B324CdAf83362865b3ff49ABa2')
            , ('Polygon Labs','Polygon','0xA1dcBDC2C34577ACD4A1152A98807B2f281A112e')
            , ('Polygon Labs','Polygon','0x9e281D4e26E1a4e7C27014E2ca8Cee7F2D44fa52')
            , ('Polygon Labs','Polygon','0x76FCb8ae3365A487E6EA235386C1cf3AbADeDA60')
            , ('Polygon Labs','Polygon','0x9523B120C75640469f1D16490Da0388928229452')
            , ('Polygon Labs','Polygon','0x153F3A70e4400c211d9B482b62aD721Bb02F96F6')
            , ('Polygon Labs','Polygon','0xd5dD012019C58882Dd507A8b3fCBB7b62e9a24c3')
            , ('Polygon Labs','Polygon','0xfff23108338C218F895d75980E14688218D4E92a')
            , ('Polygon Labs','Polygon','0xF744e153Ef63f7EEe4a58e0F13761D16C2125EE3')
            , ('Polygon Labs','Polygon','0x0a8B10FE8Bd3072351600Adef4796F3F7aF72Ab0')
            , ('Polygon Labs','Polygon','0x971b4079A618F72Fa0F1792b07ed5923dfBF3500')
            , ('Polygon Labs','Polygon','0x80c08de1a05Df2bD633CF520754e40fdE3C794d30')
            , ('Polygon Labs','Polygon','0x4a288FA07fC40F701e4fd2620F0a14338e12a4D7')
            , ('Polygon Labs','Polygon','0xD8Dfc729cBd05381647EB5540D756f4f8Ad63eec')
            -- PayAI facilitators
            , ('PayAI','Solana','2wKupLR9q6wXYppw8Gr2NvWxKBUqm4PPJKkQfoxHDBg4')
            , ('PayAI','Solana','CjNFTjvBhbJJd2B5ePPMHRLx1ELZpa8dwQgGL727eKww')
            , ('PayAI','Solana','8B5UKhwfAyFW67h58cBkQj1Ur6QXRgwWJJcQp8ZBsDPa')
            , ('PayAI','Base','0xc6699d2aada6c36dfea5c248dd70f9cb0235cb63')
            , ('PayAI','Base','0xb2bd29925cbbcea7628279c91945ca5b98bf371b')
            , ('PayAI','Base','0x25659315106580ce2a787ceec5efb2d347b539c9')
            , ('PayAI','Base','0xb8f41cb13b1f213da1e94e1b742ec1323235c48f')
            , ('PayAI','Base','0xe575fa51af90957d66fab6d63355f1ed021b887b')
            , ('PayAI','Base','0x03a3f7ce8e21e6f8d9fa14c67d8876b2470dc2f1')
            , ('PayAI','Base','0x675707bc7d03089f820c1b7d49f7480083e8f4df')
            , ('PayAI','Base','0xf46833d4ac4f0f1405cc05c30edfd86770f721c9')
            , ('PayAI','Base','0x2daaef6f941de214bf7d6daf322bc6bc7406accb')
            , ('PayAI','Base','0x2fae4026a31f19183947f0a6045ef975ebfa9ca8')
            , ('PayAI','Base','0xe299c486066739c4a31609e1268d93229632dd47')
            , ('PayAI','Base','0x6ccf245c883f9f3c6caee0687aa61daf7bc96e32')
            , ('PayAI','Base','0xaf990eef9846b63d896056050fdc0b28bca9c24b')
            , ('PayAI','Base','0x489c40fc3c2a19ad8cb275b7dd6aa194e9219c4f')
            , ('PayAI','Base','0x9df61a719ddae27c20a63a417271cc2c704654bd')
            , ('PayAI','Polygon','0xc6699d2aada6c36dfea5c248dd70f9cb0235cb63')
            , ('PayAI','Polygon','0xb2bd29925cbbcea7628279c91945ca5b98bf371b')
            , ('PayAI','Polygon','0x03a3f7ce8e21e6f8d9fa14c67d8876b2470dc2f1')
            , ('PayAI','Polygon','0x675707bc7d03089f820c1b7d49f7480083e8f4df')
    ) v(facilitator_name, chain, facilitator_address)
    WHERE facilitator_name IS NOT NULL
)
SELECT 
    facilitator_name
    , chain
    , facilitator_address
    , source_priority
FROM (
    SELECT
        facilitator_name
        , chain
        , facilitator_address
        , 'x402scan repo' AS source_priority
    FROM latest_snapshot

    UNION ALL

    SELECT
        facilitator_name
        , chain
        , facilitator_address
        , 'x402.watch' AS source_priority
    FROM watch_facilitators

    UNION ALL

    SELECT
        facilitator_name
        , chain
        , facilitator_address
        , 'manual' AS source_priority
    FROM manual_facilitators
) combined
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY chain, facilitator_address
    ORDER BY CASE source_priority 
        WHEN 'x402scan repo' THEN 0 
        WHEN 'x402.watch' THEN 1 
        ELSE 2 
    END
) = 1

