-- Silver orders: one clean row per order.
-- Bronze text becomes typed, renamed columns. Rejected rows go to ops.quarantine_orders.

-- Step 1. Convert every row and give it a verdict. This view is not stored.
-- try_cast returns NULL when text cannot be converted, instead of stopping the pipeline.
CREATE TEMPORARY VIEW orders_checked AS
WITH typed AS (
  SELECT
    try_cast(o_orderkey AS BIGINT)             AS order_key,
    try_cast(o_custkey AS BIGINT)              AS customer_key,
    trim(o_orderstatus)                        AS order_status,
    try_cast(o_totalprice AS DECIMAL(18,2))    AS total_price,
    try_cast(o_orderdate AS DATE)              AS order_date,
    trim(o_orderpriority)                      AS order_priority,
    trim(o_clerk)                              AS clerk,
    try_cast(o_shippriority AS INT)            AS ship_priority,
    o_comment                                  AS order_comment,
    batch_number,
    source_file,
    ingested_at,
    to_json(struct(o_orderkey, o_custkey, o_orderstatus, o_totalprice, o_orderdate)) AS raw_record
  FROM bronze.orders
),
judged AS (
  SELECT *,
    CASE
      WHEN order_key IS NULL                         THEN 'missing order key'
      WHEN customer_key IS NULL                      THEN 'missing customer key'
      WHEN order_date IS NULL                        THEN 'invalid order date'
      WHEN total_price IS NULL OR total_price < 0    THEN 'invalid total price'
    END AS rule_broken
  FROM typed
),
numbered AS (
  -- Valid rows come first, so a damaged copy can never push out the good row.
  SELECT *,
    row_number() OVER (
      PARTITION BY order_key
      ORDER BY CASE WHEN rule_broken IS NULL THEN 0 ELSE 1 END, batch_number DESC, source_file
    ) AS copy_number
  FROM judged
)
SELECT *,
  CASE
    WHEN rule_broken IS NOT NULL THEN rule_broken
    WHEN copy_number > 1         THEN 'duplicate'
  END AS reject_reason,
  rule_broken IS NULL AND copy_number > 1 AS is_duplicate
FROM numbered;

-- Step 2. Keep the good rows. The pipeline counts how many rows pass and fail each rule.
CREATE OR REFRESH MATERIALIZED VIEW silver.orders (
  CONSTRAINT order_key_present      EXPECT (order_key IS NOT NULL)                          ON VIOLATION DROP ROW,
  CONSTRAINT customer_key_present   EXPECT (customer_key IS NOT NULL)                       ON VIOLATION DROP ROW,
  CONSTRAINT order_date_valid       EXPECT (order_date IS NOT NULL)                         ON VIOLATION DROP ROW,
  CONSTRAINT total_price_valid      EXPECT (total_price IS NOT NULL AND total_price >= 0)   ON VIOLATION DROP ROW,
  CONSTRAINT not_a_duplicate        EXPECT (NOT is_duplicate)                                   ON VIOLATION DROP ROW,
  CONSTRAINT order_status_known     EXPECT (order_status IN ('O', 'F', 'P')),
  CONSTRAINT batch_number_present   EXPECT (batch_number IS NOT NULL)                       ON VIOLATION FAIL UPDATE
)
COMMENT 'One row per order. Typed, validated and deduplicated.'
TBLPROPERTIES ('quality' = 'silver')
AS SELECT
  order_key, customer_key, order_status, total_price, order_date, order_priority, clerk, ship_priority,
  order_comment, batch_number, source_file, ingested_at,
  is_duplicate   -- always false here: the rule above needs the column
FROM orders_checked;

-- Step 3. Keep the rejected rows as evidence, with the reason and the original text.
CREATE OR REFRESH MATERIALIZED VIEW ops.quarantine_orders
COMMENT 'One row per rejected order row, with the reason and the original values.'
AS SELECT reject_reason, order_key, raw_record, batch_number, source_file, ingested_at
FROM orders_checked
WHERE reject_reason IS NOT NULL;
