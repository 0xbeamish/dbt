{{config(materialized="table", snowflake_warehouse="WORLD_LIBERTY_FINANCIAL")}}

WITH reserve_contract AS (
    SELECT address
    FROM (
        VALUES
            ('0x0b6076Ad8B790301084B2584c994e636984245d7'), -- Partner
            ('0x2914bC46e429c5A86b718C60b7Ac5584C504618B'), -- Partner
            ('0x61Af7a48B0EeA8481E5A055A35f829d0e8505fE3'), -- Partner
            ('0xE7FB629aef768F09a9D2a9a7Fe193ffaa000FcE7'), -- Partner
            ('0x7F73813ba278b9D2061971DAa6A086BD5766E5D1'), -- Partner
            ('0x2887f96c5B3DC08dbE1312017310B2F26b228E31'), -- Team
            ('0x64Af8f0e5883cad8e26908836c22E79d6472d081'), -- Partner
            ('0x7e99042e82204Df12C3D783C6795e8b7dDCf3FCe'), -- Team
            ('0xF7C9C6BFC102e09a64C6b2248C3d4cb8e01360AA'), -- Team
            ('0xBa57a914B20840C2b0DF8F4152cCa2e4960BEff1'), -- Team
            ('0xEe7f7f53F0D0c8c56A38e97c5a58E4d321A174dC'), -- Team
            ('0xF32e3596f555546ACc4aD6Ef67e1ABF36b134748'), -- Team
            ('0x1246E490308db61DCa45ead613f47430De3830ad'), -- Team
            ('0x6ae707786AC6E88CfFf96febDDF42034f18b4e1C'), -- Team
            ('0x99E4256100552Bfc3a22AC92561f26cb9637bEA1'), -- Partner
            ('0xde9Ee918685F886e14d742C8584BA2cE96d486EB'), -- Team
            ('0xdf4C9370D10b811351A269819c2A79209dC5f7Eb'), -- Team
            ('0x81df2c977b245aF2598CFDAa599D3d515390Dd9d'), -- Team
            ('0x92C3619b6297aB3347F936EE31a9C1429cFc8493'), -- Team
            ('0x5be9a4959308A0D0c7bC0870E319314d8D957dBB'), -- Treasury
            ('0xA40dD20C8630d5518E490EFC5Fb4b59e3Cdff3AA'), -- Team
            ('0xED1b00895c5Db8ac09e2E94267819Ed2f1AE06Fb'), -- Team
            ('0x3b54F4FBfafD0e7167Dcd70594e2d1B8BCBfe4E9'), -- Team
            ('0x7b80a4166390E86Bd2193eBF3a2256eDC545aD73'), -- Team
            ('0x90FAB54FD77BEC60D59844A7d22a3DE41b734989'), -- Team
            ('0x813d37dB4330fCf39FA5fb1beB0df603e5b02B80'), -- Team
            ('0x5851a4148233d84FCBF255109F99bbDd6c8C9cBA'), -- Team
            ('0xb0D28072304f61132D62dCC4078d0D2Ddaa73613'), -- Team
            ('0x33c59F63771f2Ab4c9f20c3955526416F02528CA'), -- Team
            ('0xd250b4888433cc080f510F243B24Aea2413E89Ef'), -- Team
            ('0xf0cC01B37086bC122a3D63C615dab379478D2745')  -- Partner
    ) AS t(address)
)

SELECT 
    DISTINCT address,
    NULL AS name,
    'world_liberty_financial' AS artemis_application_id,
    'ethereum' AS chain,
    NULL AS is_token,
    NULL AS is_fungible,
    'treasury' AS type,
    SYSDATE()::TIMESTAMP_NTZ AS last_updated
FROM reserve_contract