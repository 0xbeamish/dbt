{{ config(materialized="table", tags=["stellar"]) }}


-- Step 1: Define the date spine & constants
WITH date_spine AS (
  SELECT 
    day
  FROM UNNEST(GENERATE_DATE_ARRAY('2021-01-01', CURRENT_DATE())) AS day
)
, constants as (
    select 
        100000000000 as original_supply,
        5443902087.3472865 as inflation_max_supply,
        100000000000 + 5443902087.3472865 as max_supply_xlm --confirmed in from XLM documentation: https://dashboard.stellar.org & official stellar API: https://dashboard.stellar.org/api/v2/lumens/ 
)
, uncreated_tokens as (
    select 0 as uncreated_tokens --https://stellar.org/blog/developers/transaction-submission-timeouts-and-dynamic-fees-faq confirmed here
)


-- Step 2: Map wallet-to-category (with comments for wallet names)
, wallet_categories AS (
  SELECT * FROM UNNEST([
    -- [SDF Use-Case Investment - Enterprise Fund]
    STRUCT('GDUY7J7A33TQWOSOQGDO776GGLM3UQERL4J3SPT56F6YS4ID7MLDERI4' AS address, 'use_case_investment' AS category),
    -- [SDF Use-Case Investment - New Products]
    ('GCPWKVQNLDPD4RNP5CAXME4BEDTKSSYRR4MMEL4KG65NEGCOGNJW7QI2', 'use_case_investment'),

    -- [SDF Direct Development (Hot 5)]
    ('GAPV2C4BTHXPL2IVYDXJ5PUU7Q3LAXU7OAQDP7KVYHLCNM2JTAJNOQQI', 'direct_development'),
    -- [SDF Direct Development (Hot 4)]
    ('GAKGC35HMNB7A3Q2V5SQU6VJC2JFTZB6I7ZW77SJSMRCOX2ZFBGJOCHH', 'direct_development'),
    -- [SDF Direct Development (Hot 3)]
    ('GCVLWV5B3L3YE6DSCCMHLCK7QIB365NYOLQLW3ZKHI5XINNMRLJ6YHVX', 'direct_development'),
    -- [SDF Direct Development (Hot 2)]
    ('GATL3ETTZ3XDGFXX2ELPIKCZL7S5D2HY3VK4T7LRPD6DW5JOLAEZSZBA', 'direct_development'),
    -- [SDF Direct Development (Hot 1)]
    ('GCEZYB47RSSSR6RMHQDTBWL4L6RY5CY2SPJU3QHP3YPB6ALPVRLPN7OQ', 'direct_development'),
    -- [SDF Direct Development]
    ('GB6NVEN5HSUBKMYCE5ZOWSK5K23TBWRUQLZY3KNMXUZ3AQ2ESC4MY4AQ', 'direct_development'),
    -- [SDF Direct Development (Old)]
    ('GB6D7BSIOPC7FTRLVMVRFPBQRFXWWDU3XXFU5YFSOPN4PQALNMQC7ANB', 'direct_development'),

    -- [SDF Ecosystem Support - Currency Support]
    ('GAMGGUQKKJ637ILVDOSCT5X7HYSZDUPGXSUW67B2UKMG2HEN5TPWN3LQ', 'ecosystem_support'),
    -- [SDF Ecosystem Support - Developer Support]
    ('GCVJDBALC2RQFLD2HYGQGWNFZBCOD2CPOTN3LE7FWRZ44H2WRAVZLFCU', 'ecosystem_support'),

    -- [SDF User Acquisition - Marketing Support]
    ('GBEVKAYIPWC5AQT6D4N7FC3XGKRRBMPCAMTO3QZWMHHACLHTMAHAM2TP', 'user_acquisition'),
    -- [SDF User Acquisition - In-App Distribution]
    ('GDKIJJIKXLOM2NRMPNQZUUYK24ZPVFC6426GZAEP3KUK6KEJLACCWNMX', 'user_acquisition'),
    -- [SDF User Acquisition - In-App Distribution (Hot)]
    ('GAX3BRBNB5WTJ2GNEFFH7A4CZKT2FORYABDDBZR5FIIT3P7FLS2EFOZZ', 'user_acquisition'),

    -- [SDF Early Employee Grants]
    ('GA6D2S6XDBT7WZIZNDGUBLXUGDAGLZGZ2SYT2JLXD4BB2W76XS66FZ2S', 'team_vesting_tokens'),
    -- [SDF Vesting Pool (Old)]
    ('GANOI26P6VAUL4NFVA4FAIOIBOR46NORONBIWUPRIGAMP7T5W5MOY4O6', 'team_vesting_tokens'),
    

    -- [SDF Operations (Old)]
    ('GAYOCVRRNXGQWREOZBDP4UEW475NKZKLA4EIEIBKBSJN2PQQWUQ5KGUH', 'foundation_owned_accounts'),
    -- [SDF Currency Support (Hot)]
    ('GANII5Y2LABEBK74NWNKS4NREX2T52YTBGQDRDKVBFRIIF5VE4ORYOVY', 'foundation_owned_accounts'),
    -- [SDF BTC Giveaway Program]
    ('GBVVWWN4YP76FKGO7RB42FSZDYD2PBXY2PJY3F6JJWLYU74TKUG775UP', 'foundation_owned_accounts'),
    -- [SDF Marketing (Hot)]
    ('GBI5PADO5TEDY3R6WFAO2HEKBTTZS4LGR77XM4AHGN52H45ENBWGDFOH', 'foundation_owned_accounts'),
    -- [Developer Support (Hot)]
    ('GCKJZ2YVECFGLUDJ5T7NZMJPPWERBNYHCXT2MZPXKELFHUSYQR5TVHJQ', 'foundation_owned_accounts'),
    -- [SDF Developer Support (Hot 2)]
    ('GC3ITNZSVVPOWZ5BU7S64XKNI5VPTRSBEXXLS67V4K6LEUETWBMTE7IH', 'foundation_owned_accounts'),
    -- [SDF In-App Distribution (Hot 2)]
    ('GDWXQOTIIDO2EUK4DIGIBLEHLME2IAJRNU6JDFS5B2ZTND65P7J36WQZ', 'foundation_owned_accounts'),
    -- [SDF Escrow Jan 1 2023]
    ('GA2VRL65L3ZFEDDJ357RGI3MAOKPJZ2Z3IJTPSC24I4KDTNFSVEQURRA', 'foundation_owned_accounts'),
    -- [SDF Escrow Jan 1 2021]
    ('GBA6XT7YBQOERXT656T74LYUVJ6MEIOC5EUETGAQNHQHEPUFPKCW5GYM', 'foundation_owned_accounts'),
    -- [SDF Escrow Jan 1 2022]
    ('GD2D6JG6D3V52ZMPIYSVHYFKVNIMXGYVLYJQ3HYHG5YDPGJ3DCRGPLTP', 'foundation_owned_accounts'),

    -- [Burn Account]
    ('GALAXYVOIDAOPZTDLHILAJQKCVVFMD4IKLXLSZV5YHO7VY74IWZILUTO', 'burns')
  ])
)

-- Step 3: Raw balances per account per day
, balances AS (
  SELECT
    DATE(closed_at) AS date,
    account_id,
    MAX(balance) AS balance
  FROM {{ source("CRYPTO_STELLAR", "accounts") }}
  GROUP BY date, account_id
)

-- Step 4: Matrix of date/account and join balances
, filled_balances AS (
  SELECT
    d.day AS date,
    wc.address,
    wc.category,
    b.balance
  FROM date_spine d
  CROSS JOIN wallet_categories wc
  LEFT JOIN balances b
    ON wc.address = b.account_id AND d.day = b.date
)

-- Step 5: Forward fill balances per wallet
, forward_filled AS (
  SELECT
    date,
    category,
    LAST_VALUE(balance IGNORE NULLS) OVER (
      PARTITION BY address ORDER BY date
      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS balance
  FROM filled_balances
)

-- Step 6: Aggregate by category per date
, category_daily AS (
  SELECT
    date,
    category,
    SUM(balance) AS category_balance
  FROM forward_filled
  GROUP BY date, category
)

-- Step 8: Pivot into final output
SELECT
  date,
  max(constants.original_supply) as original_supply,
  max(constants.inflation_max_supply) as inflation_max_supply,
  max(constants.max_supply_xlm) as max_supply,
  max(uncreated_tokens.uncreated_tokens) as uncreated_tokens,
  max(constants.max_supply_xlm) - max(uncreated_tokens.uncreated_tokens) as total_supply,

  -- XLM burn account
  SUM(CASE WHEN category = 'burns' THEN category_balance ELSE 0 END) AS burned_tokens,
  -- foundation-controlled supply (excludes unvested_tokens)
  (
    SUM(CASE WHEN category = 'use_case_investment' THEN category_balance ELSE 0 END) +
    SUM(CASE WHEN category = 'direct_development' THEN category_balance ELSE 0 END) +
    SUM(CASE WHEN category = 'ecosystem_support' THEN category_balance ELSE 0 END) +
    SUM(CASE WHEN category = 'user_acquisition' THEN category_balance ELSE 0 END) +
    SUM(CASE WHEN category = 'foundation_owned_accounts' THEN category_balance ELSE 0 END)
  ) AS foundation_balances,

  max(constants.max_supply_xlm) - max(uncreated_tokens.uncreated_tokens) - 
    (
        SUM(CASE WHEN category = 'use_case_investment' THEN category_balance ELSE 0 END) +
        SUM(CASE WHEN category = 'direct_development' THEN category_balance ELSE 0 END) +
        SUM(CASE WHEN category = 'ecosystem_support' THEN category_balance ELSE 0 END) +
        SUM(CASE WHEN category = 'user_acquisition' THEN category_balance ELSE 0 END) +
        SUM(CASE WHEN category = 'foundation_owned_accounts' THEN category_balance ELSE 0 END)
    )
    - SUM(CASE WHEN category = 'burns' THEN category_balance ELSE 0 END) as issued_supply,

  -- team-allocated but not circulating
  SUM(CASE WHEN category = 'team_vesting_tokens' THEN category_balance ELSE 0 END) AS unvested_tokens,

  max(constants.max_supply_xlm) - max(uncreated_tokens.uncreated_tokens) - 
    (
        SUM(CASE WHEN category = 'use_case_investment' THEN category_balance ELSE 0 END) +
        SUM(CASE WHEN category = 'direct_development' THEN category_balance ELSE 0 END) +
        SUM(CASE WHEN category = 'ecosystem_support' THEN category_balance ELSE 0 END) +
        SUM(CASE WHEN category = 'user_acquisition' THEN category_balance ELSE 0 END) +
        SUM(CASE WHEN category = 'foundation_owned_accounts' THEN category_balance ELSE 0 END)
    )
    - SUM(CASE WHEN category = 'burns' THEN category_balance ELSE 0 END)
    - SUM(CASE WHEN category = 'team_vesting_tokens' THEN category_balance ELSE 0 END) as circulating_supply_native,


FROM category_daily
cross join constants
cross join uncreated_tokens
GROUP BY date
ORDER BY date DESC