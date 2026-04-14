{{ 
    config(
        materialized="incremental",
        tags=["stellar"],
        unique_key=["date", "ticker"]
    )
}}

{% set max_date = get_max_timestamp(this, "date") %}

WITH 
-- Raw transfers
daily_transfers AS (
    SELECT
        DATE(tt.closed_at) AS date,
        CONCAT(tt.asset_code, 'X') AS ticker,
        tt.asset_issuer AS contract_address,
        tt.transaction_hash,
        tt.event_topic,
        tt.from AS from_address,
        tt.to AS to_address,
        tt.amount 
    FROM {{ source("CRYPTO_STELLAR", "token_transfers_raw") }} tt
    WHERE 1=1
        AND asset_code IN ('WTGX', 'SPXU', 'TECH', 'FLTT', 'WTSI', 'WTSY', 'WTTS', 'TIPS', 'WTST', 'WTLG', 'EQTY', 'MODR', 'LNGV')
        AND LOWER(asset_issuer) IN (
            LOWER('GDMBNMFJ3TRFLASJ6UGETFME3PJPNKPU24C7KFDBEBPQFG2CI6UC3JG6'), -- WTGXX | Although these are listed as token addresses https://www.wisdomtree.com/investments/digital-funds they are actually asset issuers IDs on Stellar Network
            LOWER('GDJBVX3QA5HJPBSAU5VIX2W6MC37NU4UFXPKEGK42SJCYN6AEQ4Z6COM'), -- SPXUX 
            LOWER('GDSAW27GPR7EWKPTFDPGN2WWZYUHBFKVDBLOUUEKSNKHID4ZWUVOBF5R'), -- TECHX 
            LOWER('GBTZKH3RNKW46XEZNCGZEBAGJISKDZKQXKSQ2N5G5SFX36TLWKKR6QJ6'), -- FLTTX 
            LOWER('GAD22PDBRFEMXAKPFDP4JGDFWKKD6VPXWUWEAXBS6ZYJYFFQDUN7HAFG'), -- WTSIX 
            LOWER('GB3ZUC7FGDEEBXY3BDEJWMPNGBFA66YRI4QQT6PBO3ZT6F33S7RL36VF'), -- WTSYX 
            LOWER('GBBV5CF7UPA2PYRPA632URLB55BWML7X4H33ZRCDWMTULOXDGPHJR5VI'), -- WTTSX 
            LOWER('GAJ4KSYLVBJKQ4UBPKJJXPYWVIRZWVTIYRMHBXTHGCDS4XJXXYEUALVD'), -- TIPSX 
            LOWER('GDEBI5X7J4IDXCSVV3KPFZIHQRCBVF3DAZMS5H7KYOBK45T6XYGDE77P'), -- WTSTX 
            LOWER('GAK7PE7DD4ZRJQN3VBCQFBKFV53JGUM2SQATQAKLFK6MVONPGNYK34XH'), -- WTLGX 
            LOWER('GAKODZFS4MV36JGDTULJACWJKBJCO33CJTVTWSQFSUV7XLZJNXTDH6D6'), -- EQTYX 
            LOWER('GANULT25TFO6V6BFWSEG4VSCR4QXBNHV5T344R2AFZEPE6B324LVLOOJ'), -- MODRX 
            LOWER('GAHOGWBAWNIKESGNNW7Y7JU5KL54HIEHJGY6Y5QLY6YR3J7WZIDHLC6D') -- LNGVX 
        )
        {% if is_incremental() %}
            AND DATE(DATE_TRUNC(closed_at, day)) >= DATE_SUB('{{ max_date }}', INTERVAL 5 day)
        {% endif %}
),

-- Unique addresses seen sending/receiving per day/ticker
dau_raw AS (
    SELECT DISTINCT date, from_address AS address, ticker
    FROM daily_transfers
    WHERE from_address <> '0x0000000000000000000000000000000000000000'
    UNION ALL
    SELECT DISTINCT date, to_address AS address, ticker
    FROM daily_transfers
    WHERE to_address <> '0x0000000000000000000000000000000000000000'
),

-- Aggregate DAU per day/ticker
dau_agg AS (
    SELECT
        date,
        ticker,
        COUNT(DISTINCT address) AS dau
    FROM dau_raw
    GROUP BY 1, 2
),

-- Aggregate TXNs + token movement per day/ticker
txns_agg AS (
    SELECT
        date,
        ticker,
        COUNT(DISTINCT transaction_hash) AS txns,
        SUM(CASE WHEN event_topic = 'mint' THEN amount ELSE 0 END) AS mints_native,
        SUM(CASE WHEN event_topic = 'burn' THEN amount ELSE 0 END) AS burns_native,
        SUM(CASE WHEN event_topic = 'transfer' THEN amount ELSE 0 END) AS transfers_native
    FROM daily_transfers
    GROUP BY 1, 2
),

-- Daily balances + holders per asset
daily_balances AS (
    SELECT
        day AS date,
        CONCAT(asset_code, 'X') AS ticker,
        asset_issuer AS contract_address,
        SUM(liquidity_pool_balance + offer_balance + trustline_balance) AS balance_native,
        SUM(total_accounts_with_liquidity_pool_balance + total_accounts_with_offer_balance + total_accounts_with_trustline_balance) AS holders
    FROM {{ source("CRYPTO_STELLAR_DBT", "asset_balances__daily_agg") }}
    WHERE 1=1
        AND asset_code IN ('WTGX', 'SPXU', 'TECH', 'FLTT', 'WTSI', 'WTSY', 'WTTS', 'TIPS', 'WTST', 'WTLG', 'EQTY', 'MODR', 'LNGV')
        AND LOWER(asset_issuer) IN (
            LOWER('GDMBNMFJ3TRFLASJ6UGETFME3PJPNKPU24C7KFDBEBPQFG2CI6UC3JG6'), -- WTGXX | Although these are listed as token addresses https://www.wisdomtree.com/investments/digital-funds they are actually asset issuers IDs on Stellar Network
            LOWER('GDJBVX3QA5HJPBSAU5VIX2W6MC37NU4UFXPKEGK42SJCYN6AEQ4Z6COM'), -- SPXUX 
            LOWER('GDSAW27GPR7EWKPTFDPGN2WWZYUHBFKVDBLOUUEKSNKHID4ZWUVOBF5R'), -- TECHX 
            LOWER('GBTZKH3RNKW46XEZNCGZEBAGJISKDZKQXKSQ2N5G5SFX36TLWKKR6QJ6'), -- FLTTX 
            LOWER('GAD22PDBRFEMXAKPFDP4JGDFWKKD6VPXWUWEAXBS6ZYJYFFQDUN7HAFG'), -- WTSIX 
            LOWER('GB3ZUC7FGDEEBXY3BDEJWMPNGBFA66YRI4QQT6PBO3ZT6F33S7RL36VF'), -- WTSYX 
            LOWER('GBBV5CF7UPA2PYRPA632URLB55BWML7X4H33ZRCDWMTULOXDGPHJR5VI'), -- WTTSX 
            LOWER('GAJ4KSYLVBJKQ4UBPKJJXPYWVIRZWVTIYRMHBXTHGCDS4XJXXYEUALVD'), -- TIPSX 
            LOWER('GDEBI5X7J4IDXCSVV3KPFZIHQRCBVF3DAZMS5H7KYOBK45T6XYGDE77P'), -- WTSTX 
            LOWER('GAK7PE7DD4ZRJQN3VBCQFBKFV53JGUM2SQATQAKLFK6MVONPGNYK34XH'), -- WTLGX 
            LOWER('GAKODZFS4MV36JGDTULJACWJKBJCO33CJTVTWSQFSUV7XLZJNXTDH6D6'), -- EQTYX 
            LOWER('GANULT25TFO6V6BFWSEG4VSCR4QXBNHV5T344R2AFZEPE6B324LVLOOJ'), -- MODRX 
            LOWER('GAHOGWBAWNIKESGNNW7Y7JU5KL54HIEHJGY6Y5QLY6YR3J7WZIDHLC6D') -- LNGVX 
        )
        {% if is_incremental() %}
            AND DATE(DATE_TRUNC(day, day)) >= DATE_SUB('{{ max_date }}', INTERVAL 5 day)
        {% endif %}
    GROUP BY 1, 2, 3
)

-- Final aggregation
SELECT
    db.date,
    db.ticker,
    db.contract_address,
    COALESCE(da.dau, 0) AS dau,
    COALESCE(tx.txns, 0) AS txns,
    COALESCE(tx.mints_native, 0) AS mints_native,
    COALESCE(tx.burns_native, 0) AS burns_native,
    COALESCE(tx.transfers_native, 0) AS transfers_native,
    db.balance_native,
    db.holders
FROM daily_balances db
LEFT JOIN dau_agg da ON db.date = da.date AND db.ticker = da.ticker
LEFT JOIN txns_agg tx ON db.date = tx.date AND db.ticker = tx.ticker