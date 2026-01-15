# TVL Helper Agent

CLI tool for adding TVL data for new protocols to Artemis.

## Objective

**Get to ~85-90% of DeFiLlama TVL coverage.**

Our users' sheets and API calls are failing because we no longer support many TVL metrics that we used to support. This guide helps you systematically add missing protocol TVL data.

## High-Level Workflow

### 1. Identify Missing Protocols

Compare DeFiLlama's top protocols for a chain against what we have:

```sql
-- Compare Artemis TVL vs DeFiLlama for a chain (e.g., BSC)
SELECT date, chain, sum(tvl), 'Art - LRT/LST Excluded'
FROM common.prod_core.ez_protocol_datahub_by_chain
WHERE tvl > 0
AND chain = 'bsc'
AND not contains(sectors, 'liquid_staking')
AND not contains(sectors, 'liquid_restaking')
GROUP BY 1, 2

UNION ALL

SELECT date, defillama_chain_name, tvl, 'DFL'
FROM pc_dbt_db.prod.fact_defillama_chain_tvls
WHERE defillama_chain_name = 'bsc';
```

**Finding gaps:**
- Look at [DeFiLlama's top protocols by TVL](https://defillama.com/chain/ethereum) for your target chain
- Cross-reference with `common.prod_core.ez_protocol_datahub_by_chain`
- For older protocols no longer in top 10, check Messari's "State of XYZ" reports

### 2. For Each Missing Protocol

1. **Figure out how DeFiLlama pulls the data** - Check their [adapters repo](https://github.com/DefiLlama/DefiLlama-Adapters)
2. **Implement the lowest-lift first-party solution** - See decision tree below
3. **Every protocol needs `ez_metrics` AND `ez_metrics_by_chain`** - Required for protocol_datahub

### 3. Refresh Protocol Datahub Pipeline

After adding protocols, run these commands to see TVL in the dashboard:

```bash
# 1. Generate schema for the new asset (in dbt/ directory)
make generate_schema
# This prompts: "enter project names, separated by commas:" - enter your protocol name(s)

# 2. Compile DBT models (in dbt/ directory)
dbt compile

# 3. Create protocol datahub entry (in gokustats-back-end/ directory)
python manage.py runscript create_protocol_datahub

# 4. Build protocol datahub models (in dbt/ directory)
dbt build -s *protocol*datahub* --target prod
```

**Note:** Steps 1, 2, 4 run in the `dbt/` repo. Step 3 runs in `gokustats-back-end/` with Django environment activated.

### Special Cases

- **Dead protocols**: Use `get_defillama_protocol_metrics` macro for a one-time snapshot (e.g., [Serum](https://defillama.com/protocol/serum))
- **Missing ez_metrics_by_chain**: Some protocols (e.g., kinetiq) just need the by_chain model added
- **LSTs/LRTs**: Skip these - focus on DeFi protocols that aren't "grayed out" on DeFiLlama

---

## Quick Start

```bash
cd dbt/dbt_scripts
source ../syncenv

# Compare Artemis vs DeFiLlama TVL for a chain
python -m tvl_helper compare bsc

# Research a protocol's addresses
python -m tvl_helper research lista --chain bsc

# Generate SQL files for a protocol
python -m tvl_helper generate lista --chain bsc --type lending_pool -a 0x1234...
```

## Decision Tree: Which Approach to Use?

```
Is the protocol on an EVM chain with static contract addresses?
├── YES → Use this TVL Helper CLI
│   - Generate SQL models via `tvl_helper generate`
│   - Data flows through DBT address balances macro
│
└── NO → Does the protocol have a public API?
    ├── YES → Create a Modal scraper in modal-pipelines/
    │   - Write directly to DLT_LANDING
    │   - Create DBT models to consume the data
    │   - Examples: babylon_tvl_scraper.py, tbtc_tvl_scraper.py
    │
    └── NO → Manual investigation needed
        - Check DeFiLlama adapters for methodology
        - May need custom data source
```

---

## EVM Chains: Use TVL Helper CLI

For protocols on EVM-compatible chains (Ethereum, BSC, Arbitrum, etc.) that have **static contract addresses**, use this CLI:

### Workflow

1. **Compare**: Identify gaps between Artemis and DeFiLlama
   ```bash
   python -m tvl_helper compare bsc --min-tvl 1000000
   ```

2. **Research**: Get protocol details and suggested address type
   ```bash
   python -m tvl_helper research lista --chain bsc
   ```

3. **Generate**: Create SQL model files
   ```bash
   python -m tvl_helper generate lista --chain bsc --type lending_pool \
       -a 0x1234... -a 0x5678...
   ```

4. **Manual Step**: Add ref to `dim_global_labeled_addresses.sql`
   ```sql
   ref("fact_lista_bsc_addresses"),
   ```

5. **Build & Validate**:
   ```bash
   dbt build -s fact_lista_bsc_addresses fact_lista_bsc_tvl
   python -m tvl_helper validate lista --chain bsc
   ```

### Supported Chains
- ethereum, arbitrum, base, optimism, polygon, avalanche, bsc, mantle, sei, solana

### Address Types
- `lending_pool` - Lending protocols (Aave, Compound)
- `treasury` - Protocol treasuries
- `pool` - DEX/AMM pools
- `lst_pool` - Liquid staking pools
- `spot_pool` - Spot trading pools

---

## Bitcoin & API-Based Protocols: Create Modal Scrapers

For protocols that **don't have static addresses** or require **API integration**, create a Modal scraper in `modal-pipelines/pipelines/`.

### CRITICAL: Always Match DeFiLlama's Data Sources

**Before building any scraper, you MUST verify you're using the same data sources as DeFiLlama.**

1. **Check DeFiLlama's adapter first**: `https://github.com/DefiLlama/DefiLlama-Adapters/tree/main/projects/<protocol-slug>`
2. **Identify ALL data sources** they use (APIs, on-chain data, etc.)
3. **Use the SAME sources** in your scraper - don't substitute with alternatives
4. **Validate output** against DeFiLlama (should be within ~5%)

**Example of what can go wrong:**
- Lightning Network: 1ML reports ~2,600 BTC, but DeFiLlama uses mempool.space which reports ~5,500 BTC
- Using the wrong source = 50% TVL discrepancy

**Validation query after deploying:**
```sql
-- Compare scraper vs DeFiLlama
WITH scraper AS (
    SELECT date_trunc('day', snapshot_timestamp)::date as date, tvl_btc,
           row_number() over (partition by date_trunc('day', snapshot_timestamp)::date order by snapshot_timestamp desc) as rn
    FROM DLT_LANDING.RAW_<PROTOCOL>_TVL.raw_<protocol>_tvl
),
defillama AS (
    SELECT date, tvl / <current_price> as implied_btc
    FROM PC_DBT_DB.PROD.fact_defillama_protocol_tvls
    WHERE defillama_protocol_id = '<protocol_id>'
)
SELECT s.date, s.tvl_btc as scraper_btc, d.implied_btc as defillama_btc,
       (s.tvl_btc - d.implied_btc) / d.implied_btc * 100 as pct_diff
FROM scraper s
JOIN defillama d ON s.date = d.date
WHERE s.rn = 1
ORDER BY s.date DESC
LIMIT 5;
```

If `pct_diff` is > 5%, investigate the data source mismatch.

### When to Use Modal Scrapers

- **Bitcoin protocols**: Self-custodial staking, payment channels, custody wallets
- **Protocols with public APIs**: Direct TVL endpoints
- **Dynamic address sets**: Addresses change over time (tx hash resolution)
- **Non-EVM chains**: When address balance tracking isn't available

### Protocol-Specific Strategies

Different protocols require different approaches based on how they store/report TVL:

| Strategy | When to Use | Example Protocols |
|----------|-------------|-------------------|
| **Direct API** | Protocol exposes TVL endpoint | Babylon (`/stats` endpoint) |
| **Proof-of-Funds** | Protocol publishes custody addresses | tBTC (wallet addresses from API) |
| **Network Stats** | TVL is network-level metric | Lightning Network (channel capacity) |
| **TX Resolution** | TVL stored in UTXOs by tx hash | b14g (resolve tx hashes via mempool.space) |
| **Subgraph/TheGraph** | Protocol has indexed on-chain data | Many DeFi protocols |

### Bitcoin TVL Scraper Examples

| Protocol | Methodology | API | Strategy |
|----------|-------------|-----|----------|
| Babylon | Self-custodial BTC staking | `staking-api.babylonlabs.io/v2/stats` | Direct API |
| tBTC | Custody wallets | `api.tbtcscan.com/tbtc/proof-of-funds` | Proof-of-Funds |
| Lightning | Payment channel capacity | `mempool.space/api/v1/lightning/statistics/latest` | Network Stats |
| b14g | TX hash resolution via mempool.space | `api.b14g.xyz` + `mempool.space/api` | TX Resolution |

### Modal Scraper Template

```python
"""
<Protocol> TVL Scraper

<Brief description of methodology>

API: <API URL>
"""

import logging
from datetime import datetime
from typing import Any, Dict, Iterator

import modal
import requests

from .src.config import service_dagster_snowflake_creds, standard_image
from .src.etl import create_dlt_snowflake_pipeline

app = modal.App("<protocol>-tvl-scraper")

logger = logging.getLogger(__name__)
logging.basicConfig(level=logging.INFO)

REQUEST_TIMEOUT = 30
USER_AGENT = "Artemis-<Protocol>-TVL-Scraper/1.0"
API_URL = "<api_endpoint>"


def fetch_<protocol>_tvl() -> Dict[str, Any]:
    """Fetch <Protocol> TVL from their API."""
    response = requests.get(
        API_URL,
        timeout=REQUEST_TIMEOUT,
        headers={"User-Agent": USER_AGENT}
    )
    response.raise_for_status()
    data = response.json()

    return {
        "protocol": "<protocol>",
        "chain": "bitcoin",  # or appropriate chain
        "tvl_btc": <calculate_tvl>,
        "methodology": "<methodology_type>",
        "source_url": API_URL,
        # Add protocol-specific fields...
    }


@app.function(
    image=standard_image,
    secrets=[service_dagster_snowflake_creds],
    schedule=modal.Cron("0 0 * * *", timezone="America/New_York"),  # Daily at midnight EST
    timeout=300,
    retries=modal.Retries(max_retries=2, backoff_coefficient=2.0, initial_delay=1.0),
)
def <protocol>_tvl_handler():
    """Fetch <Protocol> TVL and load to Snowflake via DLT."""
    import time
    import dlt

    start_time = time.time()

    logger.info("=" * 80)
    logger.info("Starting <Protocol> TVL Scraper")
    logger.info("=" * 80)

    try:
        # Step 1: Fetch data from API
        logger.info("Fetching data from <Protocol> API...")
        data = fetch_<protocol>_tvl()
        logger.info(f"<Protocol> TVL: {data['tvl_btc']:,.2f} BTC")

        # Step 2: Load to Snowflake via DLT
        logger.info("Loading data to Snowflake...")

        pipeline = create_dlt_snowflake_pipeline("raw_<protocol>_tvl")

        @dlt.resource(
            name="raw_<protocol>_tvl",
            write_disposition="append",
        )
        def <protocol>_resource() -> Iterator[Dict[str, Any]]:
            snapshot_timestamp = datetime.utcnow()
            yield {
                "snapshot_timestamp": snapshot_timestamp,
                **data,
            }

        load_info = pipeline.run(<protocol>_resource())
        logger.info(f"DLT load info: {load_info}")

        elapsed_time = time.time() - start_time
        logger.info("=" * 80)
        logger.info(f"SUCCESS! Total execution time: {elapsed_time:.2f}s")
        logger.info("=" * 80)

        return {
            "status": "success",
            "tvl_btc": data["tvl_btc"],
            "execution_time": elapsed_time,
        }

    except Exception as e:
        elapsed_time = time.time() - start_time
        logger.error("=" * 80)
        logger.error(f"FAILURE after {elapsed_time:.2f}s")
        logger.error(f"Error: {str(e)}")
        logger.error("=" * 80)
        raise


@app.local_entrypoint()
def main():
    """Local entry point for testing."""
    result = <protocol>_tvl_handler.remote()
    logger.info(f"Result: {result}")
```

### Modal Scraper Guidelines

1. **One source per scraper**: Each scraper should fetch from a single API source
2. **Write to DLT**: Use `create_dlt_snowflake_pipeline()` from `src/etl.py`
3. **Destination**: Data goes to `DLT_LANDING.<dataset_name>.<resource_name>`
4. **Schedule**: Daily at midnight EST (`0 0 * * *`, timezone="America/New_York")
5. **Logging**: Use `logger = logging.getLogger(__name__)`, not `logging.info()` directly
6. **User-Agent**: Always include a descriptive User-Agent header
7. **Timeouts**: Set appropriate `REQUEST_TIMEOUT` (default 30s) and function `timeout`
8. **Retries**: Use `modal.Retries(max_retries=2, backoff_coefficient=2.0, initial_delay=1.0)`

### Testing & Deployment

```bash
cd modal-pipelines
source syncenv

# Test locally
modal run -m pipelines.<protocol>_tvl_scraper

# Deploy
modal deploy -m pipelines.<protocol>_tvl_scraper
```

### Complex Resolution Pattern (b14g example)

For protocols where TVL requires multi-step resolution:

```python
def calculate_tvl() -> dict:
    # Step 1: Fetch identifiers (tx hashes, addresses, etc.)
    identifiers = fetch_identifiers()

    # Step 2: Resolve identifiers to addresses
    addresses = set()
    for id in identifiers:
        resolved = resolve_identifier(id)  # e.g., via mempool.space
        addresses.update(resolved)
        time.sleep(RATE_LIMIT_DELAY)  # Respect rate limits

    # Step 3: Get balances for all addresses
    total_balance = 0
    for addr in addresses:
        balance = get_address_balance(addr)
        total_balance += balance
        time.sleep(RATE_LIMIT_DELAY)

    return {
        "tvl_btc": total_balance,
        "unique_addresses": len(addresses),
        # ...
    }
```

---

## DBT Integration: Consuming Modal Scraper Data

After creating Modal scrapers, you need DBT models to transform the raw data into usable TVL metrics.

### Step 1: Add DBT Sources

Add source definitions in `models/staging/<chain>/__<chain>__sources.yml`:

```yaml
# Protocol TVL Sources (from Modal scrapers via DLT)
- name: DLT_<PROTOCOL>_TVL
  schema: raw_<protocol>_tvl
  database: DLT_LANDING
  tables:
    - name: raw_<protocol>_tvl
```

### Step 2: Create Fact TVL Model

Create `models/staging/<chain>/fact_<chain>_protocol_tvl.sql`:

```sql
{{
    config(
        materialized="table",
        snowflake_warehouse="<CHAIN>",
    )
}}

with
    -- Get latest snapshot per day from scraper
    scraper_data as (
        select
            date_trunc('day', snapshot_timestamp)::date as date,
            tvl_btc,
            row_number() over (
                partition by date_trunc('day', snapshot_timestamp)::date
                order by snapshot_timestamp desc
            ) as rn
        from {{ source('DLT_<PROTOCOL>_TVL', 'raw_<protocol>_tvl') }}
    ),

    -- Get prices for USD conversion
    prices as (
        select
            date_trunc('day', timestamp)::date as date,
            avg(price) as price
        from {{ source('DUNE_PRICES', 'hour') }}
        where blockchain = '<chain>' and symbol = '<TOKEN>'
        group by 1
    ),

    -- Convert to USD
    tvl_with_usd as (
        select
            s.date,
            s.tvl_btc,
            s.tvl_btc * p.price as tvl
        from scraper_data s
        left join prices p on s.date = p.date
        where s.rn = 1
    )

select
    date,
    tvl_btc,
    tvl
from tvl_with_usd
where date < current_date()  -- Exclude incomplete current day
order by date desc
```

### Step 3: Add Schema YAML with Tests

Create `models/staging/<chain>/_test_fact_<chain>_protocol_tvl.yml`:

```yaml
models:
- name: fact_<chain>_protocol_tvl
  description: >
    Aggregated TVL for <chain> protocols.
    Uses DeFiLlama historical data before cutover and native Modal scrapers after.
  tests:
  - dbt_expectations.expect_table_row_count_to_be_between:
      min_value: 1
      max_value: 10000000
  columns:
  - name: DATE
    description: Date of the TVL snapshot
    tests:
    - not_null
    - unique
    - dbt_expectations.expect_column_to_exist
    - dbt_expectations.expect_row_values_to_have_recent_data:
        datepart: day
        interval: 2
        severity: warn
  - name: TVL_BTC
    description: Total TVL denominated in native token (e.g., BTC)
    tests:
    - not_null:
        severity: warn
    - dbt_expectations.expect_column_to_exist
    - dbt_expectations.expect_column_values_to_be_between:
        min_value: 0
        max_value: 1000000
        severity: warn
  - name: TVL
    description: Total TVL denominated in USD
    tests:
    - not_null:
        severity: warn
    - dbt_expectations.expect_column_to_exist
    - dbt_expectations.expect_column_values_to_be_between:
        min_value: 0
        max_value: 100000000000
        severity: warn
```

**Key tests to include:**
- `not_null` - Ensures critical columns have values
- `unique` - Ensures no duplicate dates
- `expect_row_values_to_have_recent_data` - Alerts if data is stale (scraper failures)
- `expect_column_values_to_be_between` - Catches data anomalies (negative TVL, impossibly high values)

### Step 4: Update EZ Metrics

Add the TVL to the chain's `ez_<chain>_metrics.sql`:

```sql
-- Add CTE
protocol_tvl as (
    select date, tvl_btc, tvl
    from {{ ref("fact_<chain>_protocol_tvl") }}
),

-- Add to date_spine list
{{ custom_date_spine(ctes_list=[
    ...,
    'protocol_tvl'
]) }}

-- Add to select
, protocol_tvl.tvl as tvl

-- Add join
left join protocol_tvl using (date)
```

---

## Historical Data Strategy

**IMPORTANT: Always prefer native historical APIs over DeFiLlama when available.**

### Decision Tree for Historical Data

```
Does the protocol's API provide historical data?
├── YES → Use native historical API (preferred)
│   - Backfill historical data on first scraper run
│   - No DeFiLlama dependency needed
│   - Example: Lightning Network (mempool.space/api/v1/lightning/statistics/3y)
│
└── NO → Use DeFiLlama cutover pattern
    - Historical data from DeFiLlama before cutover date
    - Native scraper data from cutover date onward
    - Example: tBTC, Babylon, b14g (only have current state APIs)
```

### Checking for Historical API Support

Before implementing a scraper, check if the protocol's API supports historical queries:

1. **Check API documentation** for historical endpoints (e.g., `/history`, `/statistics/3y`)
2. **Inspect DeFiLlama's adapter** - they may use a historical endpoint we can use directly
3. **Test the API** - try adding date parameters or look for time-series endpoints

**Example APIs with historical data:**
- mempool.space Lightning: `GET /api/v1/lightning/statistics/3y` (3 years of weekly data)
- Some DeFi protocols: Subgraph queries with block height parameters

**Example APIs without historical data (current state only):**
- tBTC proof-of-funds API
- Babylon staking stats API
- Most protocol-specific APIs

### Native Historical Backfill Pattern (Preferred)

When the API provides historical data, implement backfill in your scraper:

```python
def check_needs_backfill() -> bool:
    """Check if we need to backfill by querying existing data count."""
    # Query Snowflake to check if data exists
    # Return True if fewer records than expected
    pass

def fetch_historical() -> List[dict]:
    """Fetch all historical data from the API."""
    response = requests.get(HISTORICAL_API_URL)
    return [transform(record) for record in response.json()]

def fetch_latest() -> dict:
    """Fetch latest data point."""
    response = requests.get(LATEST_API_URL)
    return transform(response.json())

@app.function(...)
def handler():
    if check_needs_backfill():
        historical_data = fetch_historical()
        # Load historical data to Snowflake

    # Always fetch and append latest
    latest_data = fetch_latest()
    # Load latest to Snowflake
```

**DBT Model (no DeFiLlama dependency):**
```sql
-- Protocol TVL from native scraper (with historical backfill)
-- No DeFiLlama dependency - API provides historical data

with scraper_data as (
    select
        date_trunc('day', snapshot_timestamp)::date as date,
        tvl_btc,
        row_number() over (
            partition by date_trunc('day', snapshot_timestamp)::date
            order by snapshot_timestamp desc
        ) as rn
    from {{ source('DLT_<PROTOCOL>_TVL', 'raw_<protocol>_tvl') }}
)
select date, tvl_btc from scraper_data where rn = 1
```

---

## DeFiLlama Cutover Pattern (Fallback)

**Only use this pattern when the protocol's API doesn't provide historical data.**

### Finding DeFiLlama Protocol IDs

1. Go to `https://defillama.com/protocol/<protocol-slug>`
2. Open browser DevTools (Network tab)
3. Look for API calls to `api.llama.fi/protocol/<slug>`
4. The response contains the protocol ID

Common Bitcoin protocol IDs:
- Babylon: `5258`
- tBTC: `2535`
- Lightning: `231`
- b14g: `5541`

### Cutover Model Pattern

```sql
{{
    config(
        materialized="table",
        snowflake_warehouse="<CHAIN>",
    )
}}

-- Cutover date: when we switched from DeFiLlama to native scrapers
{% set cutover_date = 'YYYY-MM-DD' %}

with
    -- Historical data from DeFiLlama (before cutover)
    defillama_historical as (
        select
            date,
            case
                when defillama_protocol_id = '<ID1>' then '<protocol1>'
                when defillama_protocol_id = '<ID2>' then '<protocol2>'
            end as protocol,
            tvl
        from {{ ref('fact_defillama_protocol_tvls') }}
        where
            defillama_protocol_id in ('<ID1>', '<ID2>', ...)
            and date < '{{ cutover_date }}'
    ),

    -- Going-forward data from native Modal scrapers (from cutover onward)
    scraper_data as (
        select
            date_trunc('day', snapshot_timestamp)::date as date,
            '<protocol>' as protocol,
            tvl_btc,
            row_number() over (
                partition by date_trunc('day', snapshot_timestamp)::date
                order by snapshot_timestamp desc
            ) as rn
        from {{ source('DLT_<PROTOCOL>_TVL', 'raw_<protocol>_tvl') }}
        where date_trunc('day', snapshot_timestamp)::date >= '{{ cutover_date }}'
    ),

    -- ... price conversion, union, aggregation ...

select
    date,
    tvl_btc,
    tvl
from final_tvl
where date < current_date()  -- Exclude incomplete current day
order by date desc
```

### Key Points

1. **Set cutover_date** to the day you deployed the scrapers
2. **Use DeFiLlama protocol-level IDs**, not chain-level data (more accurate)
3. **Exclude current date** until price data is available (`where date < current_date()`)
4. **Take latest snapshot per day** using `row_number()` window function

---

## Testing TVL Models

### Running Tests in Dev

Always test your models before creating a PR:

```bash
# Set up environment (answer 'y' to drop dev schema)
source syncenv <<< "y"

# Build model and run all tests
dbt build -s fact_<chain>_protocol_tvl --target dev

# Build both fact and ez_metrics to verify integration
dbt build -s fact_<chain>_protocol_tvl ez_<chain>_metrics --target dev

# Preview the data
dbt show -s fact_<chain>_protocol_tvl --target dev --limit 10
```

### Test with Hardcoded Prices

When price data isn't available for the current day (common issue), temporarily hardcode for testing:

```sql
prices as (
    select
        date_trunc('day', timestamp)::date as date,
        avg(price) as price
    from {{ source('DUNE_PRICES', 'hour') }}
    where blockchain = 'bitcoin' and symbol = 'BTC'
    group by 1

    union all

    -- TEMP: Hardcoded price for testing
    select 'YYYY-MM-DD'::date as date, 107500 as price
),
```

Also temporarily comment out the date filter to see today's data:
```sql
-- where date < current_date()
```

Then run:
```bash
source syncenv <<< "y"
dbt run -s fact_<chain>_protocol_tvl --target dev
dbt show -s fact_<chain>_protocol_tvl --target dev --limit 5
```

**Remember to revert these changes before committing!**

### Understanding Test Results

| Result | Meaning | Action |
|--------|---------|--------|
| PASS | Test passed | Good to go |
| WARN | Test failed but configured as warning | Review but not blocking |
| ERROR | Test failed | Must fix before merging |

Common warnings you may see:
- **Recency warning**: Data is older than expected (check if scraper ran)
- **Null values warning**: Some TVL values are null (check price data availability)

### Validate Against DeFiLlama

After deployment, compare your TVL against DeFiLlama:
- Acceptable variance: < 5%
- If variance is higher, investigate methodology differences

```bash
# Query your dev table
dbt show -s fact_<chain>_protocol_tvl --target dev --limit 1

# Compare against DeFiLlama:
# https://defillama.com/protocol/<protocol-slug>
```

---

## Finding Protocol APIs

1. **Check DeFiLlama**: Look at the protocol page for methodology hints
2. **DeFiLlama Adapters**: `https://github.com/DefiLlama/DefiLlama-Adapters/tree/main/projects/<slug>`
3. **Protocol Documentation**: Official docs often have API references
4. **Network Inspection**: Check what APIs the protocol's dashboard calls

---

## Current Bitcoin TVL Scrapers

Located in `modal-pipelines/pipelines/`:

| File | Protocol | TVL | Destination |
|------|----------|-----|-------------|
| `babylon_tvl_scraper.py` | Babylon Protocol | ~61K BTC | `DLT_LANDING.raw_babylon_tvl` |
| `tbtc_tvl_scraper.py` | tBTC (Threshold) | ~6K BTC | `DLT_LANDING.raw_tbtc_tvl` |
| `lightning_tvl_scraper.py` | Lightning Network | ~5.5K BTC | `DLT_LANDING.raw_lightning_tvl` |
| `b14g_tvl_scraper.py` | b14g | ~3K BTC | `DLT_LANDING.raw_b14g_tvl` |

**DBT Integration**: Each protocol has its own `fact_<protocol>_tvl.sql` model in `models/staging/<protocol>/`. These are aggregated via `ez_protocol_datahub_by_chain` for the Bitcoin chain TVL in `ez_bitcoin_metrics.sql`.

---

## Checklist: Adding a New Protocol TVL

**IMPORTANT:** Every protocol needs BOTH `ez_<protocol>_metrics` AND `ez_<protocol>_metrics_by_chain` models for protocol_datahub integration.

### For EVM Protocols (Address-Based)
- [ ] Research protocol addresses via DeFiLlama adapters
- [ ] Generate SQL files with `tvl_helper generate`
- [ ] Add ref to `dim_global_labeled_addresses.sql`
- [ ] Create `models/projects/<protocol>/core/` directory (**folder name MUST match database name!**)
- [ ] Create `ez_<protocol>_metrics.sql` model
- [ ] Create `ez_<protocol>_metrics_by_chain.sql` model
- [ ] Check if protocol has a CoinGecko token (see below) and add market data to `ez_metrics`
- [ ] Run `make generate_schema` to generate schema YAML with tests
- [ ] Build and test in dev: `dbt build -s <model> --target dev`
- [ ] Verify data looks correct: `dbt show -s <model> --target dev`
- [ ] Create PR

### For API-Based Protocols (Modal Scrapers)
- [ ] Identify API endpoint and methodology
- [ ] Create Modal scraper in `modal-pipelines/pipelines/`
- [ ] Test locally with `modal run`
- [ ] Deploy with `modal deploy`
- [ ] Create `models/staging/<protocol>/` directory
- [ ] Add source YAML: `__<protocol>__sources.yml`
- [ ] Create `fact_<protocol>_tvl.sql` model
- [ ] Create `models/projects/<protocol>/core/` directory (**folder name MUST match database name!**)
- [ ] Create `ez_<protocol>_metrics.sql` model
- [ ] Create `ez_<protocol>_metrics_by_chain.sql` model
- [ ] Check if protocol has a CoinGecko token (see below) and add market data to `ez_metrics`
- [ ] Run `make generate_schema` to generate schema YAML with tests
- [ ] Test in dev: `dbt build -s fact_<protocol>_tvl ez_<protocol>_metrics --target dev`
- [ ] Verify all tests pass (warnings OK, errors must fix)
- [ ] Create PR

### Adding CoinGecko Market Data

Many protocols have native tokens. If a protocol has a CoinGecko listing, add market data to its `ez_metrics`:

**Step 1: Find the CoinGecko ID**
1. Search for the protocol token on [CoinGecko](https://www.coingecko.com/)
2. Copy the slug from the URL: `https://www.coingecko.com/en/coins/<coingecko-id>`

**Step 2: Add to ez_metrics.sql**
```sql
-- Add CTE for market data
, market_data AS ({{ get_coingecko_metrics("<coingecko-id>") }})

-- Add columns to SELECT
SELECT
    date_spine.date
    , '<protocol>' as artemis_id
    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv
    -- Usage Metrics
    , tvl_data.tvl
    ...
FROM date_spine
LEFT JOIN tvl_data using (date)
LEFT JOIN market_data using (date)  -- Add this join
```

**Example CoinGecko IDs:**
| Protocol | CoinGecko ID |
|----------|--------------|
| Threshold | `threshold-network-token` |
| b14g | `b14g-dualcore` |
| Babylon | (no token yet) |
| Lightning | (no token) |

**Note:** Not all protocols have tokens. Skip this step for protocols without a native token.

### Before Creating PR: Generate Schema Files
```bash
# Generate schema files for the new protocol (creates __<protocol>__schema.yml with tests)
echo "<protocol_name>" | python3 dbt_scripts/generate_schema.py
```

This creates/updates the schema YAML with:
- Column definitions
- Standard tests (not_null, unique, recency, value bounds)

### CRITICAL: Folder Name Must Match Database Name

**The protocol datahub script uses the DBT folder name to determine which Snowflake database to query.**

```python
# From create_protocol_datahub.py:
artemis_id = fqn[-3]  # Gets folder name from models/projects/<folder>/core/
sf_fqn = artemis_id + ".prod_core.ez_metrics_by_chain"
```

**Example:**
- Folder: `models/projects/threshold/core/ez_threshold_metrics_by_chain.sql`
- Config: `database='THRESHOLD'`
- Datahub queries: `threshold.prod_core.ez_metrics_by_chain` ✓ (matches THRESHOLD)

**Wrong:**
- Folder: `models/projects/tbtc/core/ez_tbtc_metrics_by_chain.sql`
- Config: `database='THRESHOLD'`
- Datahub queries: `tbtc.prod_core.ez_metrics_by_chain` ✗ (doesn't exist!)

**Always ensure your folder name matches your database name (case-insensitive).**

### After PR is Merged: Refresh Protocol Datahub

The datahub automatically discovers new protocols from the DBT manifest. After your PR is merged:

```bash
# 1. The DBT CI will deploy models to production

# 2. Trigger the Dagster datahub job (runs automatically on schedule, or trigger manually)
# From gokustats-back-end/:
python manage.py runscript create_protocol_datahub

# 3. Verify the new protocol appears in the datahub
SELECT DISTINCT artemis_id
FROM pc_dbt_db.prod.fact_datahub_metrics_by_chain_silver
WHERE chain = '<chain>'
ORDER BY artemis_id;
```

### Schema YAML Checklist
Your schema YAML should include:
- [ ] Model description explaining data sources and cutover dates
- [ ] `expect_table_row_count_to_be_between` - table-level sanity check
- [ ] `not_null` on DATE column (required)
- [ ] `unique` on DATE column (required)
- [ ] `expect_row_values_to_have_recent_data` on DATE (warns on stale data)
- [ ] `not_null` on TVL columns (warn severity - allows nulls during price gaps)
- [ ] `expect_column_values_to_be_between` on TVL columns (catches anomalies)

### Comparing TVL Coverage
Use this query to check how your additions impact overall chain TVL:

```sql
-- Compare Artemis TVL vs DeFiLlama (exclude LSTs/LRTs to match DFL methodology)
SELECT date, chain, sum(tvl), 'Artemis'
FROM common.prod_core.ez_protocol_datahub_by_chain
WHERE tvl > 0
AND chain = '<your_chain>'
AND not contains(sectors, 'liquid_staking')
AND not contains(sectors, 'liquid_restaking')
GROUP BY 1, 2

UNION ALL

SELECT date, defillama_chain_name, tvl, 'DeFiLlama'
FROM pc_dbt_db.prod.fact_defillama_chain_tvls
WHERE defillama_chain_name = '<your_chain>';
```
