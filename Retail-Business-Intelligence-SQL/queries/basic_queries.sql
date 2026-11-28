-- =====================================================================
-- queries/basic_queries.sql          (12 queries - Basic SQL)
-- Concepts: SELECT, DISTINCT, WHERE, ORDER BY, GROUP BY, HAVING, LIMIT,
--           BETWEEN, IN, LIKE, aggregate functions, NULL checks
-- Every query has: WHAT / WHY / OUTPUT / BUSINESS VALUE / INTERVIEW Q
-- =====================================================================
USE retail_bi;

-- ---------------------------------------------------------------------
-- BQ01  SELECT + ORDER BY + LIMIT : the 10 most expensive products
-- WHAT   : Lists product name, brand and price, highest price first.
-- WHY    : ORDER BY sorts; LIMIT keeps only the first N rows so we never
--          pull the whole table to the screen.
-- OUTPUT : 10 rows (Foldable Smartphone, Flagship Smartphone, ...).
-- VALUE  : Merchandisers review premium price points and margins.
-- INTERVIEW: "What is the difference between WHERE and LIMIT?"
--            WHERE filters rows by a condition; LIMIT cuts the final
--            result to N rows after sorting.
-- ---------------------------------------------------------------------
SELECT product_name, brand, unit_price
FROM   Products
ORDER BY unit_price DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- BQ02  DISTINCT : which cities do our customers live in?
-- WHAT   : Unique customer cities, alphabetically.
-- WHY    : DISTINCT removes duplicate rows from the output.
-- OUTPUT : 12 rows (one per store city).
-- VALUE  : Confirms geographic coverage before planning a campaign.
-- INTERVIEW: "DISTINCT vs GROUP BY?" Both de-duplicate; GROUP BY also
--            lets you aggregate (COUNT, SUM) per group.
-- ---------------------------------------------------------------------
SELECT DISTINCT city, state
FROM   Customers
ORDER BY city;

-- ---------------------------------------------------------------------
-- BQ03  WHERE + BETWEEN : completed orders in the festive quarter
-- WHAT   : Counts completed orders placed 1 Oct - 31 Dec 2025.
-- WHY    : BETWEEN is an inclusive range test. For DATETIME columns we use
--          '< next day' so orders at 21:30 on 31 Dec are not lost.
-- OUTPUT : one number.
-- VALUE  : Measures festive-season demand.
-- INTERVIEW: "Is BETWEEN inclusive?" Yes - both ends. Beware DATETIME:
--            BETWEEN '2025-10-01' AND '2025-12-31' stops at 00:00:00 on
--            the 31st.
-- ---------------------------------------------------------------------
SELECT COUNT(*) AS festive_q4_2025_orders
FROM   Orders
WHERE  order_status = 'Completed'
  AND  order_date >= '2025-10-01'
  AND  order_date <  '2026-01-01';

-- The same idea written with BETWEEN on a DATE value:
SELECT COUNT(*) AS orders_oct_to_dec_2025
FROM   Orders
WHERE  order_status = 'Completed'
  AND  DATE(order_date) BETWEEN '2025-10-01' AND '2025-12-31';

-- ---------------------------------------------------------------------
-- BQ04  IN : products that belong to selected categories
-- WHAT   : Product list for the sub-categories Laptops, Mobiles, Audio.
-- WHY    : IN replaces several OR conditions and is easier to read.
-- OUTPUT : 15 rows.
-- VALUE  : Category managers pull a focused catalogue extract.
-- INTERVIEW: "What does NOT IN do with NULLs?" If the list contains NULL,
--            NOT IN returns no rows - prefer NOT EXISTS.
-- ---------------------------------------------------------------------
SELECT p.product_id, p.product_name, c.category_name AS sub_category, p.unit_price
FROM   Products p
JOIN   Categories c ON c.category_id = p.category_id
WHERE  c.category_name IN ('Laptops', 'Mobiles', 'Audio')
ORDER BY c.category_name, p.unit_price DESC;

-- ---------------------------------------------------------------------
-- BQ05  LIKE : pattern matching on text
-- WHAT   : Products whose name contains "Smartphone"; customers whose
--          email starts with "ananya".
-- WHY    : % = any number of characters, _ = exactly one character.
--          'abc%' can use an index; '%abc' cannot (full scan).
-- OUTPUT : a handful of smartphone rows, then matching customers.
-- VALUE  : Quick search for support and marketing teams.
-- INTERVIEW: "Why is LIKE '%word' slow?" The leading wildcard stops the
--            optimizer from using the B-tree index.
-- ---------------------------------------------------------------------
SELECT product_id, product_name, unit_price
FROM   Products
WHERE  product_name LIKE '%Smartphone%';

SELECT customer_id, first_name, last_name, email
FROM   Customers
WHERE  email LIKE 'ananya%'
LIMIT 10;

-- ---------------------------------------------------------------------
-- BQ06  ORDER BY on multiple columns
-- WHAT   : Customers sorted by state (A-Z) then newest registration first.
-- WHY    : The second column breaks ties in the first.
-- OUTPUT : 1,250 rows (we show 15).
-- VALUE  : Regional teams see the newest customers of each state first.
-- INTERVIEW: "Default sort direction?" ASC.
-- ---------------------------------------------------------------------
SELECT customer_id, first_name, state, registration_date
FROM   Customers
ORDER BY state ASC, registration_date DESC
LIMIT 15;

-- ---------------------------------------------------------------------
-- BQ07  Aggregate functions : the "headline numbers"
-- WHAT   : Count, sum, average, min and max over completed order lines.
-- WHY    : Aggregates collapse many rows into one summary row.
-- OUTPUT : one row.
-- VALUE  : The first KPI strip of any sales dashboard.
-- INTERVIEW: "Which aggregates ignore NULL?" All except COUNT(*).
-- ---------------------------------------------------------------------
SELECT COUNT(*)                   AS order_lines,
       SUM(revenue)               AS total_revenue,
       ROUND(AVG(revenue), 2)     AS avg_line_value,
       MIN(revenue)               AS smallest_line,
       MAX(revenue)               AS largest_line,
       SUM(quantity)              AS units_sold
FROM   vw_sales_fact;

-- ---------------------------------------------------------------------
-- BQ08  GROUP BY : how many customers per acquisition channel?
-- WHAT   : Customer count per marketing channel, biggest first.
-- WHY    : GROUP BY splits rows into buckets; aggregates run per bucket.
-- OUTPUT : 5 rows.
-- VALUE  : Shows which channels bring the most sign-ups.
-- INTERVIEW: "Can you SELECT a column that is not in GROUP BY?" Not under
--            ONLY_FULL_GROUP_BY (MySQL 8 default) unless it is aggregated.
-- ---------------------------------------------------------------------
SELECT acquisition_channel, COUNT(*) AS customers
FROM   Customers
GROUP BY acquisition_channel
ORDER BY customers DESC;

-- ---------------------------------------------------------------------
-- BQ09  HAVING : filter AFTER grouping
-- WHAT   : Stores with more than 700 completed orders.
-- WHY    : WHERE runs before grouping (on rows); HAVING runs after
--          grouping (on aggregate results like COUNT).
-- OUTPUT : the busiest stores.
-- VALUE  : Identifies high-traffic stores for staffing decisions.
-- INTERVIEW: "WHERE vs HAVING?" WHERE filters rows, HAVING filters groups.
-- ---------------------------------------------------------------------
SELECT store_id, COUNT(*) AS completed_orders
FROM   Orders
WHERE  order_status = 'Completed'
GROUP BY store_id
HAVING COUNT(*) > 700
ORDER BY completed_orders DESC;

-- ---------------------------------------------------------------------
-- BQ10  COUNT(*) vs COUNT(column) vs COUNT(DISTINCT column)
-- WHAT   : Shows three different "counts" on Customers.
-- WHY    : COUNT(*) counts rows; COUNT(col) skips NULLs; DISTINCT removes
--          duplicates.
-- OUTPUT : 1250 | phones filled in | distinct cities.
-- VALUE  : Data-quality check (how many customers have no phone?).
-- INTERVIEW: "What does COUNT(phone) return if phone is NULL?" Not counted.
-- ---------------------------------------------------------------------
SELECT COUNT(*)               AS all_customers,
       COUNT(phone)           AS customers_with_phone,
       COUNT(*) - COUNT(phone) AS customers_missing_phone,
       COUNT(DISTINCT city)   AS distinct_cities
FROM   Customers;

-- ---------------------------------------------------------------------
-- BQ11  IS NULL / IS NOT NULL
-- WHAT   : Customers with no date of birth on file.
-- WHY    : NULL means "unknown"; "= NULL" never works, use IS NULL.
-- OUTPUT : ~8% of customers.
-- VALUE  : Marketing cannot run age-based campaigns for these customers.
-- INTERVIEW: "Why does WHERE phone = NULL return nothing?" NULL compared
--            with anything is UNKNOWN, not TRUE.
-- ---------------------------------------------------------------------
SELECT customer_id, first_name, last_name, city
FROM   Customers
WHERE  date_of_birth IS NULL
LIMIT 10;

-- ---------------------------------------------------------------------
-- BQ12  GROUP BY + aggregate + ORDER BY : orders and units by payment
--       status
-- WHAT   : How many payments are Completed / Failed / Refunded / Pending
--          and what money they represent.
-- WHY    : Combines GROUP BY with SUM and COUNT in one pass.
-- OUTPUT : 4 rows.
-- VALUE  : Finance sees the value tied up in failed/pending payments.
-- INTERVIEW: "Order of execution?" FROM > WHERE > GROUP BY > HAVING >
--            SELECT > ORDER BY > LIMIT.
-- ---------------------------------------------------------------------
SELECT payment_status,
       COUNT(*)              AS payments,
       ROUND(SUM(amount), 2) AS total_amount
FROM   Payments
GROUP BY payment_status
ORDER BY total_amount DESC;
