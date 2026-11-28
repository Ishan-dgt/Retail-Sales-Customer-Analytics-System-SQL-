-- =====================================================================
-- optimization/explain_and_indexing.sql
-- Query performance: EXPLAIN, EXPLAIN ANALYZE, index creation and a
-- before/after comparison for 8 common problems.
--
-- HOW TO READ THE OUTPUT
--   EXPLAIN          = the plan the optimizer WOULD use (estimates).
--   EXPLAIN ANALYZE  = executes the query and shows ACTUAL time and rows
--                      for each step (MySQL 8.0.18+).
--   Key columns in classic EXPLAIN:
--     type  : ALL (full table scan, worst) < index < range < ref < eq_ref < const
--     key   : index really used          rows : estimated rows examined
--     Extra : "Using filesort" / "Using temporary" = extra work;
--             "Using index" = covering index (table not touched).
-- Run on a FRESH database (right after insert_data.sql) so the "BEFORE"
-- plans really have no custom indexes. Each CASE creates its own index.
-- =====================================================================
USE retail_bi;
ANALYZE TABLE Orders, Order_Details, Products, Customers, Returns, Payments;

-- Baseline: indexes that exist before we add anything (PKs, UNIQUE and the
-- automatic indexes InnoDB builds for FOREIGN KEY columns)
SELECT TABLE_NAME, INDEX_NAME, GROUP_CONCAT(COLUMN_NAME ORDER BY SEQ_IN_INDEX) AS columns_in_index
FROM   information_schema.STATISTICS
WHERE  TABLE_SCHEMA = 'retail_bi' AND TABLE_NAME IN ('Orders', 'Order_Details', 'Products')
GROUP BY TABLE_NAME, INDEX_NAME ORDER BY TABLE_NAME, INDEX_NAME;

-- =====================================================================
-- CASE 1 : Filtering a date range  -> add an index on the filter column
-- =====================================================================
-- BEFORE: no index on order_date -> full table scan of every order
EXPLAIN SELECT COUNT(*) AS orders, SUM(order_id) AS dummy
FROM Orders WHERE order_date >= '2025-12-01' AND order_date < '2026-01-01';
EXPLAIN ANALYZE SELECT COUNT(*) FROM Orders WHERE order_date >= '2025-12-01' AND order_date < '2026-01-01';

CREATE INDEX idx_orders_order_date ON Orders (order_date);

-- AFTER: the optimizer jumps straight to December (type = range)
EXPLAIN SELECT COUNT(*) AS orders, SUM(order_id) AS dummy
FROM Orders WHERE order_date >= '2025-12-01' AND order_date < '2026-01-01';
EXPLAIN ANALYZE SELECT COUNT(*) FROM Orders WHERE order_date >= '2025-12-01' AND order_date < '2026-01-01';

-- =====================================================================
-- CASE 2 : Non-sargable predicate (function on the indexed column)
-- =====================================================================
-- BAD : YEAR(order_date) = 2025 wraps the column in a function, so the index
--       on order_date CANNOT be used -> scans the whole index/table.
EXPLAIN ANALYZE SELECT COUNT(*) FROM Orders WHERE YEAR(order_date) = 2025 AND MONTH(order_date) = 12;
-- GOOD: rewrite as a range on the raw column ("sargable" = Search ARGument ABLE)
EXPLAIN ANALYZE SELECT COUNT(*) FROM Orders WHERE order_date >= '2025-12-01' AND order_date < '2026-01-01';

-- =====================================================================
-- CASE 3 : Composite index = filter + sort (removes the filesort)
-- Query: a customer's 5 latest completed orders
-- =====================================================================
-- BEFORE: uses the single-column FK index on customer_id, then SORTS
EXPLAIN SELECT order_id, order_date FROM Orders
WHERE customer_id = 1082 AND order_status = 'Completed' ORDER BY order_date DESC LIMIT 5;

CREATE INDEX idx_orders_cust_status_date ON Orders (customer_id, order_status, order_date);

-- AFTER: equality columns first (customer_id, order_status), sort column last
--        (order_date) -> rows come out already ordered, no filesort
EXPLAIN SELECT order_id, order_date FROM Orders
WHERE customer_id = 1082 AND order_status = 'Completed' ORDER BY order_date DESC LIMIT 5;
-- Rule of thumb: EQUALITY columns first, then RANGE / ORDER BY column.

-- =====================================================================
-- CASE 4 : LIKE with leading wildcard vs prefix search
-- =====================================================================
CREATE INDEX idx_products_name ON Products (product_name);
EXPLAIN SELECT product_id, product_name FROM Products WHERE product_name LIKE '%Laptop%';   -- cannot use B-tree: full scan
EXPLAIN SELECT product_id, product_name FROM Products WHERE product_name LIKE 'Aurora%';    -- prefix: index range scan
-- For real "contains" search on big tables use a FULLTEXT index instead.

-- =====================================================================
-- CASE 5 : Correlated subquery  vs  window function
-- Task: products priced above their category average
-- =====================================================================
-- BEFORE: the inner query is re-run for every product row
EXPLAIN ANALYZE
SELECT p.product_id, p.product_name, p.unit_price
FROM   Products p
WHERE  p.unit_price > (SELECT AVG(p2.unit_price) FROM Products p2 WHERE p2.category_id = p.category_id);

-- AFTER: ONE pass with AVG() OVER (PARTITION BY ...)
EXPLAIN ANALYZE
SELECT product_id, product_name, unit_price
FROM  (SELECT product_id, product_name, unit_price,
              AVG(unit_price) OVER (PARTITION BY category_id) AS cat_avg
       FROM Products) x
WHERE unit_price > cat_avg;

-- =====================================================================
-- CASE 6 : Scalar subquery per row  vs  JOIN to a pre-aggregated table
-- Task: order count for every customer
-- =====================================================================
-- BEFORE: a COUNT subquery runs once per customer (see "loops=1250" in the plan).
--         NOTE: because CASE 3 already created a covering composite index, each
--         lookup is cheap here; without a usable index this pattern is the
--         classic "N+1 inside SQL" and gets slow as the table grows.
EXPLAIN ANALYZE
SELECT c.customer_id, (SELECT COUNT(*) FROM Orders o WHERE o.customer_id = c.customer_id) AS orders
FROM   Customers c;

-- AFTER: aggregate Orders once, then join
EXPLAIN ANALYZE
SELECT c.customer_id, COALESCE(o.orders, 0) AS orders
FROM   Customers c
LEFT JOIN (SELECT customer_id, COUNT(*) AS orders FROM Orders GROUP BY customer_id) o
       ON o.customer_id = c.customer_id;

-- =====================================================================
-- CASE 7 : Covering index ("Using index") for a frequent report
-- =====================================================================
-- BEFORE: no index starts with order_date + order_status. The optimizer falls
--         back to scanning the whole composite index from CASE 3
--         (estimated 7,400 rows) and builds a temporary table for the GROUP BY.
EXPLAIN SELECT order_status, COUNT(*) FROM Orders WHERE order_date >= '2025-01-01' GROUP BY order_status;
CREATE INDEX idx_orders_date_status ON Orders (order_date, order_status);
-- AFTER: a RANGE scan on the new index (estimated 4,830 rows, only 2025+) -
--        both columns live in the index, so the table is never read.
EXPLAIN SELECT order_status, COUNT(*) FROM Orders WHERE order_date >= '2025-01-01' GROUP BY order_status;

-- =====================================================================
-- CASE 8 : Efficient JOINs - index the join column, filter early
-- Task: revenue per product for December 2025
-- =====================================================================
-- Order_Details.order_id already has an index (FK) and Orders.order_date now has
-- one, so the optimizer starts from the SMALL filtered side (December orders)
-- and looks up their lines (type = ref) instead of scanning all lines.
EXPLAIN ANALYZE
SELECT p.product_name, SUM(d.line_total) AS revenue
FROM   Orders o
JOIN   Order_Details d ON d.order_id = o.order_id
JOIN   Products p      ON p.product_id = d.product_id
WHERE  o.order_status = 'Completed'
  AND  o.order_date >= '2025-12-01' AND o.order_date < '2026-01-01'
GROUP BY p.product_id, p.product_name
ORDER BY revenue DESC LIMIT 5;

-- Anti-pattern: SELECT * pulls every column over the network and defeats
-- covering indexes. Name only the columns you need.

-- =====================================================================
-- INDEX HOUSEKEEPING
-- =====================================================================
SHOW INDEX FROM Orders;

-- Invisible indexes (MySQL 8): test "what if I drop it?" without dropping
ALTER TABLE Orders ALTER INDEX idx_orders_date_status INVISIBLE;
EXPLAIN SELECT order_status, COUNT(*) FROM Orders WHERE order_date >= '2025-01-01' GROUP BY order_status;
ALTER TABLE Orders ALTER INDEX idx_orders_date_status VISIBLE;

-- Which indexes are redundant? (an index whose columns are the LEFT PREFIX of another)
-- idx_orders_order_date (order_date) is a prefix of idx_orders_date_status (order_date, order_status):
-- on a real system you would DROP the shorter one to save write cost:
--   ALTER TABLE Orders DROP INDEX idx_orders_order_date;
-- Trade-off: every index speeds up reads but slows INSERT/UPDATE/DELETE and uses disk.
