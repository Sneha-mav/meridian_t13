-- Silver order lines: one clean row per order line, linked to an order that exists.
-- Rejected rows go to ops.quarantine_order_lines. Early lines wait in ops.held_lineitem.

-- Step 1. Convert every row, give it a verdict, and check if its order has arrived.
CREATE TEMPORARY VIEW order_lines_checked AS
WITH typed AS (
  SELECT
    try_cast(l_orderkey AS BIGINT)               AS order_key,
    try_cast(l_linenumber AS INT)                AS line_number,
    try_cast(l_partkey AS BIGINT)                AS part_key,
    try_cast(l_suppkey AS BIGINT)                AS supplier_key,
    try_cast(l_quantity AS DECIMAL(18,2))        AS quantity,
    try_cast(l_extendedprice AS DECIMAL(18,2))   AS extended_price,
    try_cast(l_discount AS DECIMAL(18,2))        AS discount_rate,
    try_cast(l_tax AS DECIMAL(18,2))             AS tax_rate,
    trim(l_returnflag)                           AS return_flag,
    trim(l_linestatus)                           AS line_status,
    try_cast(l_shipdate AS DATE)                 AS ship_date,
    try_cast(l_commitdate AS DATE)               AS commit_date,
    try_cast(l_receiptdate AS DATE)              AS receipt_date,
    trim(l_shipinstruct)                         AS ship_instructions,
    trim(l_shipmode)                             AS ship_mode,
    l_comment                                    AS line_comment,
    batch_number,
    source_file,
    ingested_at,
    to_json(struct(l_orderkey, l_linenumber, l_quantity, l_extendedprice, l_discount,
                   l_shipdate, l_commitdate, l_receiptdate)) AS raw_record
  FROM bronze.lineitem
),
judged AS (
  SELECT *,
    CASE
      WHEN order_key IS NULL OR line_number IS NULL                               THEN 'missing line key'
      WHEN quantity IS NULL OR quantity <= 0                                      THEN 'invalid quantity'
      WHEN extended_price IS NULL OR extended_price < 0                           THEN 'invalid price'
      WHEN discount_rate IS NULL OR discount_rate < 0 OR discount_rate > 1        THEN 'invalid discount'
      WHEN ship_date IS NULL OR commit_date IS NULL OR receipt_date IS NULL       THEN 'invalid date'
    END AS rule_broken
  FROM typed
),
numbered AS (
  SELECT *,
    row_number() OVER (
      PARTITION BY order_key, line_number
      ORDER BY CASE WHEN rule_broken IS NULL THEN 0 ELSE 1 END, batch_number DESC, source_file
    ) AS copy_number
  FROM judged
)
SELECT n.*,
  CASE
    WHEN n.rule_broken IS NOT NULL THEN n.rule_broken
    WHEN n.copy_number > 1         THEN 'duplicate'
  END AS reject_reason,
  n.rule_broken IS NULL AND n.copy_number > 1 AS is_duplicate,
  o.order_key IS NOT NULL AS order_has_arrived
FROM numbered n
LEFT JOIN silver.orders o ON o.order_key = n.order_key;

-- Step 2. Keep good lines whose order has arrived.
CREATE OR REFRESH MATERIALIZED VIEW silver.order_lines (
  CONSTRAINT line_key_present     EXPECT (order_key IS NOT NULL AND line_number IS NOT NULL)      ON VIOLATION DROP ROW,
  CONSTRAINT quantity_valid       EXPECT (quantity IS NOT NULL AND quantity > 0)                  ON VIOLATION DROP ROW,
  CONSTRAINT price_valid          EXPECT (extended_price IS NOT NULL AND extended_price >= 0)     ON VIOLATION DROP ROW,
  CONSTRAINT discount_valid       EXPECT (discount_rate IS NOT NULL AND discount_rate BETWEEN 0 AND 1) ON VIOLATION DROP ROW,
  CONSTRAINT dates_valid          EXPECT (ship_date IS NOT NULL AND commit_date IS NOT NULL AND receipt_date IS NOT NULL) ON VIOLATION DROP ROW,
  CONSTRAINT not_a_duplicate      EXPECT (NOT is_duplicate)                                        ON VIOLATION DROP ROW,
  CONSTRAINT order_has_arrived    EXPECT (order_key IS NULL OR order_has_arrived)                 ON VIOLATION DROP ROW,
  CONSTRAINT return_flag_known    EXPECT (return_flag IN ('R', 'A', 'N')),
  CONSTRAINT batch_number_present EXPECT (batch_number IS NOT NULL)                               ON VIOLATION FAIL UPDATE
)
COMMENT 'One row per order line. Typed, validated, deduplicated and linked to an existing order.'
TBLPROPERTIES ('quality' = 'silver')
AS SELECT
  order_key, line_number, part_key, supplier_key, quantity, extended_price, discount_rate, tax_rate, return_flag,
  line_status, ship_date, commit_date, receipt_date, ship_instructions, ship_mode, line_comment,
  batch_number, source_file, ingested_at,
  is_duplicate, order_has_arrived   -- always false and true here: the rules above need the columns
FROM order_lines_checked;

-- Step 3. Rejected lines: wrong, so they never move forward.
CREATE OR REFRESH MATERIALIZED VIEW ops.quarantine_order_lines
COMMENT 'One row per rejected order line row, with the reason and the original values.'
AS SELECT reject_reason, order_key, line_number, raw_record, batch_number, source_file, ingested_at
FROM order_lines_checked
WHERE reject_reason IS NOT NULL;

-- Step 4. Held lines: correct but early. They move to Silver by themselves when their order arrives.
CREATE OR REFRESH MATERIALIZED VIEW ops.held_lineitem
COMMENT 'One row per valid order line whose order has not arrived yet.'
AS SELECT
  h.order_key, h.line_number, h.batch_number, latest.latest_batch,
  latest.latest_batch - h.batch_number AS batches_waited,
  h.raw_record, h.source_file, h.ingested_at
FROM order_lines_checked h
CROSS JOIN (SELECT max(batch_number) AS latest_batch FROM bronze.orders) latest
WHERE h.reject_reason IS NULL AND NOT h.order_has_arrived;
