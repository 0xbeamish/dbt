# Agentic Payments — PC_DBT_DB Database

## FACT_X402_ALL_TXNS

### FACT_X402_ALL_TXNS
<!-- huntress:auto — do not edit this block -->

**Database:** PC_DBT_DB
**Schema:** PROD
**Rows:** ~175 million
**Tier:** Large

**Columns:**
- `DATE` (DATE) — Transaction date
- `CHAIN` (VARCHAR) — Blockchain network identifier
- `FACILITATOR_NAME` (VARCHAR) — Payment facilitator name
- `TX_HASH` (VARCHAR) — Transaction hash
- `TOKEN_SYMBOL` (VARCHAR) — Token symbol
- `CATEGORY` (VARCHAR) — Transaction category
- `SERVER_URL` (VARCHAR) — Server endpoint URL
- `AMOUNT_USD` (NUMBER) — Transaction amount in USD
- `BUYER_ADDRESS` (VARCHAR) — Buyer wallet address
- `CIRCULAR_TXN_FLAG` (BOOLEAN) — Circular transaction indicator
- `FUNDED_BY_SELLER_FLAG` (BOOLEAN) — Seller-funded transaction indicator
- `FRAUD_FLAG` (BOOLEAN) — Fraud detection flag
- `SELLER_ADDRESS` (VARIANT) — JSON array of seller addresses

**Business Context:**
Agentic payment transactions via the x402 protocol. Tracks AI agent-to-agent and agent-to-human payments across 7 chains and 33 facilitators.

**Mandatory Filters:**
- DATE range (required for all queries)
- FRAUD_FLAG = 0 (always filter fraud by default — ~33% of transactions flagged)

**Enum Values:**
- CATEGORY (7 values): AI Generated Content, Agent to Agent Services, Data as a Service, Infrastructure & Utilities, Premium Content & Paywalls, Token Launches & Fair Mints, Other
- CHAIN: 7 supported blockchain networks
- FACILITATOR_NAME: 33 payment facilitators

**Gotchas:**
- Schema is 'PROD', NOT 'PROD_CORE' — this is different from COMMON database tables
- SELLER_ADDRESS is a JSON ARRAY — use PARSE_JSON or FLATTEN to access individual addresses
- ~33% of transactions are flagged as fraud — always include FRAUD_FLAG = 0 filter by default

<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
This table is the primary fact table for analyzing agentic payment transactions on the x402 protocol. Use DATE range filtering for performance. When analyzing seller participation, remember to parse the SELLER_ADDRESS JSON array.
<!-- /annotations -->
