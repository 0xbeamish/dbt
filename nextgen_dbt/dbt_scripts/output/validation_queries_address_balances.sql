-- Validation Queries for agg_evm_address_balances Classification Logic
-- Run these after the table build completes to validate the new columns

-- Query 1: Check address_type distribution
-- Expected: Should see 'treasury', 'bridge', 'token', NULL (user addresses)
SELECT
    address_type,
    COUNT(DISTINCT address) as unique_addresses,
    COUNT(*) as total_rows
FROM CORE.EVM.address_balances
GROUP BY address_type
ORDER BY total_rows DESC;

-- Query 2: Check is_reserve_for_this_token flag
-- Expected: Should see TRUE for treasury/bridge addresses that match parent_contract_address
SELECT
    is_reserve_for_this_token,
    address_type,
    COUNT(DISTINCT address) as unique_addresses,
    COUNT(*) as total_rows
FROM CORE.EVM.address_balances
GROUP BY is_reserve_for_this_token, address_type
ORDER BY is_reserve_for_this_token DESC, total_rows DESC;

-- Query 3: Verify circulating balances are zeroed for reserves
-- Expected: When is_reserve_for_this_token = TRUE, circulating balances should be 0
SELECT
    is_reserve_for_this_token,
    address_type,
    SUM(CASE WHEN balance_circulating_native = 0 THEN 1 ELSE 0 END) as rows_with_zero_circulating,
    SUM(CASE WHEN balance_circulating_native != 0 THEN 1 ELSE 0 END) as rows_with_nonzero_circulating,
    COUNT(*) as total_rows
FROM CORE.EVM.address_balances
GROUP BY is_reserve_for_this_token, address_type
ORDER BY is_reserve_for_this_token DESC;

-- Query 4: Sample reserves with their balances
-- Expected: Reserves should have balance_native > 0 but balance_circulating_native = 0
SELECT
    address,
    contract_address,
    address_type,
    address_subtype,
    is_reserve_for_this_token,
    balance_native,
    balance_circulating_native,
    balance_usd,
    balance_circulating_usd,
    block_date
FROM CORE.EVM.address_balances
WHERE is_reserve_for_this_token = TRUE
    AND balance_native != 0
LIMIT 20;

-- Query 5: Check for any reserves that incorrectly have non-zero circulating balance
-- Expected: Should return 0 rows (all reserves should have circulating = 0)
SELECT
    address,
    contract_address,
    address_type,
    is_reserve_for_this_token,
    balance_native,
    balance_circulating_native,
    balance_usd,
    balance_circulating_usd
FROM CORE.EVM.address_balances
WHERE is_reserve_for_this_token = TRUE
    AND (balance_circulating_native != 0 OR balance_circulating_usd != 0)
LIMIT 10;

-- Query 6: Verify parent_contract_address matching logic
-- Expected: Show examples where address is a reserve for a specific token
SELECT
    ab.address,
    ab.contract_address as token_address,
    ab.address_type,
    ab.address_subtype,
    pc.parent_contract_address,
    ab.is_reserve_for_this_token,
    ab.balance_native,
    ab.balance_circulating_native
FROM CORE.EVM.address_balances ab
LEFT JOIN GOLD.PROTOCOL_CONTRACTS.protocol_contracts pc
    ON LOWER(ab.address) = LOWER(pc.contract_address)
    AND ab.artemis_chain_id = pc.artemis_chain_id
    AND pc.is_current = TRUE
WHERE ab.address_type IN ('treasury', 'bridge')
LIMIT 20;

-- Query 7: Check total vs circulating supply difference
-- Expected: Should show reduction in circulating supply when reserves are excluded
SELECT
    contract_address,
    block_date,
    SUM(balance_native) as total_supply,
    SUM(balance_circulating_native) as circulating_supply,
    SUM(balance_native) - SUM(balance_circulating_native) as reserves_excluded,
    COUNT(CASE WHEN is_reserve_for_this_token = TRUE THEN 1 END) as reserve_addresses
FROM CORE.EVM.address_balances
GROUP BY contract_address, block_date
HAVING reserves_excluded > 0
ORDER BY reserves_excluded DESC
LIMIT 20;
