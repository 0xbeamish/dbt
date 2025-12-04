{{
    config(
        materialized="table",
        snowflake_warehouse="KAMINO",
    )
}}

SELECT
    individual_record.value:timestamp::timestamp as timestamp,
    individual_record.value:market::string as market,
    individual_record.value:reserve::string as reserve,
    individual_record.value:symbol::string as symbol,
    individual_record.value:status::string as status,
    individual_record.value:decimals::string as decimals,
    individual_record.value:mintAddress::string as mint_address,
    individual_record.value:borrowTvl::string as borrow_tvl,
    individual_record.value:depositTvl::string as deposit_tvl,
    individual_record.value:totalSupply::string as total_supply,
    individual_record.value:totalBorrows::string as total_borrows,
    individual_record.value:totalLiquidity::string as total_liquidity,
    individual_record.value:borrowInterestAPY::string as borrow_interest_apy,
    individual_record.value:supplyInterestAPY::string as supply_interest_apy,
    individual_record.value:borrowFactor::string as borrow_factor,
    individual_record.value:exchangeRate::string as exchange_rate,
    individual_record.value:assetPriceUSD::string as asset_price_usd,
    individual_record.value:assetOraclePriceUSD::string as asset_oracle_price_usd,
    individual_record.value:loanToValue::string as loan_to_value,
    individual_record.value:liquidationThreshold::string as liquidation_threshold,
    individual_record.value:maxLiquidationBonus::string as max_liquidation_bonus,
    individual_record.value:minLiquidationBonus::string as min_liquidation_bonus,
    individual_record.value:protocolTakeRate::string as protocol_take_rate,
    individual_record.value:utilizationRatio::string as utilization_ratio,
    individual_record.value:accumulatedProtocolFees::string as accumulated_protocol_fees,
    individual_record.value:borrowCurve::string as borrow_curve,
    individual_record.value:reserveBorrowLimit::string as reserve_borrow_limit,
    individual_record.value:reserveDepositLimit::string as reserve_deposit_limit,
    individual_record.value:mintTotalSupply::string as mint_total_supply,
    individual_record.value:borrowLimitCrossedTimestamp::string as borrow_limit_crossed_timestamp,
    individual_record.value:depositLimitCrossedTimestamp::string as deposit_limit_crossed_timestamp,
    individual_record.value:borrowLimitOutsideElevationGroup::string as borrow_limit_outside_elevation_group,
    individual_record.value:borrowOutsideElevationGroup::string as borrow_outside_elevation_group,
    individual_record.value:borrowLimitAgainstCollateralInElevationGroups::string as borrow_limit_against_collateral_in_elevation_groups,
    individual_record.value:borrowedAgainstCollateralInElevationGroups::string as borrowed_against_collateral_in_elevation_groups,
    individual_record.value:hostFixedInterestRate::string as host_fixed_interest_rate
FROM {{ source('PROD_LANDING', 'raw_kamino_markets_reserve_data') }},
        lateral flatten (input => parse_json(source_json)) record,
        lateral flatten (input => parse_json(record.value:source_json)) individual_record
QUALIFY ROW_NUMBER() OVER (PARTITION BY timestamp, market, reserve ORDER BY extraction_date DESC) = 1