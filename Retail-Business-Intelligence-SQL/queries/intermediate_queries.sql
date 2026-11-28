-- =====================================================================
-- queries/intermediate_queries.sql   (15 queries - Intermediate SQL)
-- Concepts: INNER/LEFT/RIGHT/self JOIN, subqueries, correlated subqueries,
--           EXISTS, CASE, UNION / UNION ALL, date & string functions,
--           NULL handling
-- =====================================================================
USE retail_bi;

-- ---------------------------------------------------------------------
-- IQ01  INNER JOIN (3 tables) : order list with customer and store
-- WHAT   : Latest 10 orders with the customer's name and store.
-- WHY    : INNER JOIN keeps only rows that match in BOTH tables - every
--          order has a customer and a store, so nothing is lost.
-- OUTPUT : 10 rows.
-- VALUE  : A readable order feed for customer-service teams.
-- INTERVIEW: "What does INNER JOIN return?" Only matching rows.
-- ---------------------------------------------------------------------
SELECT o.order_id, o.order_date,
       CONCAT(c.first_name, ' ', c.last_name) AS customer,
       s.store_name, o.sales_channel, o.order_status
FROM   Orders o
JOIN   Customers c ON c.customer_id = o.customer_id
JOIN   Stores    s ON s.store_id    = o.store_id
ORDER BY o.order_date DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- IQ02  LEFT JOIN + IS NULL ("anti-join") : customers who NEVER ordered
-- WHAT   : Registered customers with no order at all.
-- WHY    : LEFT JOIN keeps every customer; where no order matches, the
--          order columns are NULL - we filter on that.
-- OUTPUT : 44 customers (registered but never bought).
-- VALUE  : A ready-made list for an activation / first-purchase campaign.
-- INTERVIEW: "How do you find rows in A that are missing in B?"
--            LEFT JOIN ... WHERE B.key IS NULL (or NOT EXISTS).
-- ---------------------------------------------------------------------
SELECT c.customer_id, c.first_name, c.last_name, c.registration_date, c.acquisition_channel
FROM   Customers c
LEFT JOIN Orders o ON o.customer_id = c.customer_id
WHERE  o.order_id IS NULL
ORDER BY c.registration_date;

-- ---------------------------------------------------------------------
-- IQ03  RIGHT JOIN : every store with its number of orders
-- WHAT   : Order counts per store; a store without orders still shows 0.
-- WHY    : RIGHT JOIN keeps all rows of the RIGHT table (Stores). It is the
--          mirror image of LEFT JOIN - most teams simply write LEFT JOIN
--          with the tables swapped.
-- OUTPUT : 12 rows.
-- VALUE  : Guarantees no store disappears from a report.
-- INTERVIEW: "Can every RIGHT JOIN be rewritten as a LEFT JOIN?" Yes -
--            swap the table order.
-- ---------------------------------------------------------------------
SELECT s.store_id, s.store_name, COUNT(o.order_id) AS orders
FROM   Orders o
RIGHT JOIN Stores s ON s.store_id = o.store_id
GROUP BY s.store_id, s.store_name
ORDER BY orders DESC;

-- ---------------------------------------------------------------------
-- IQ04  Multi-table JOIN + GROUP BY : revenue by category
-- WHAT   : Revenue and units for each parent category.
-- WHY    : The self-join on Categories walks sub-category -> parent.
-- OUTPUT : 6 rows.
-- VALUE  : Shows which departments carry the business.
-- INTERVIEW: "What is a self join?" A table joined to itself using two
--            aliases (here Categories sc and pc).
-- ---------------------------------------------------------------------
SELECT pc.category_name AS category,
       SUM(d.quantity)   AS units,
       ROUND(SUM(d.line_total), 2) AS revenue
FROM   Order_Details d
JOIN   Orders     o  ON o.order_id = d.order_id AND o.order_status = 'Completed'
JOIN   Products   p  ON p.product_id = d.product_id
JOIN   Categories sc ON sc.category_id = p.category_id
JOIN   Categories pc ON pc.category_id = sc.parent_category_id
GROUP BY pc.category_name
ORDER BY revenue DESC;

-- ---------------------------------------------------------------------
-- IQ05  SELF JOIN : employee and their manager
-- WHAT   : Each store manager with the regional manager they report to.
-- WHY    : Employees.manager_id points back to Employees.employee_id.
-- OUTPUT : 12 rows.
-- VALUE  : Org-chart reporting from a single table.
-- INTERVIEW: "When do you need a self join?" Hierarchies stored in one
--            table (employee-manager, category-parent).
-- ---------------------------------------------------------------------
SELECT CONCAT(e.first_name, ' ', e.last_name) AS store_manager,
       s.store_name,
       CONCAT(m.first_name, ' ', m.last_name) AS regional_manager
FROM   Employees e
JOIN   Employees m ON m.employee_id = e.manager_id
JOIN   Stores    s ON s.store_id    = e.store_id
WHERE  e.job_title = 'Store Manager'
ORDER BY s.store_name;

-- ---------------------------------------------------------------------
-- IQ06  Subquery in WHERE : customers who spent more than the average
-- WHAT   : Customers whose lifetime revenue is above the customer average.
-- WHY    : The inner query returns one number (the average) that the outer
--          query compares against.
-- OUTPUT : the above-average spenders (top rows shown).
-- VALUE  : Builds a "above-average spender" audience.
-- INTERVIEW: "Scalar vs table subquery?" Scalar returns 1 value; a table
--            subquery returns rows (used with IN / EXISTS / FROM).
-- ---------------------------------------------------------------------
SELECT customer_id, customer_name, lifetime_revenue
FROM   vw_customer_360
WHERE  lifetime_revenue > (SELECT AVG(lifetime_revenue) FROM vw_customer_360 WHERE completed_orders > 0)
ORDER BY lifetime_revenue DESC
LIMIT 15;

-- ---------------------------------------------------------------------
-- IQ07  Subquery in FROM (derived table) : average of per-customer totals
-- WHAT   : First totals per customer, then averages those totals.
-- WHY    : You cannot nest AVG(SUM(...)) directly, so we aggregate in a
--          derived table and aggregate again outside.
-- OUTPUT : one row.
-- VALUE  : Average revenue per buying customer (ARPU).
-- INTERVIEW: "Why must a derived table have an alias?" MySQL requires it.
-- ---------------------------------------------------------------------
SELECT ROUND(AVG(per_customer.total), 2) AS avg_revenue_per_buying_customer,
       COUNT(*)                          AS buying_customers
FROM  (SELECT customer_id, SUM(order_total) AS total
       FROM   vw_order_totals
       WHERE  order_status = 'Completed'
       GROUP BY customer_id) AS per_customer;

-- ---------------------------------------------------------------------
-- IQ08  Correlated subquery : products priced above their category average
-- WHAT   : Each product compared with the average price of ITS category.
-- WHY    : The inner query references the outer row (p.category_id), so it
--          is re-evaluated per product. Powerful but can be slow on huge
--          tables - see optimization/ for the window-function alternative.
-- OUTPUT : the "premium" products in each sub-category.
-- VALUE  : Price-positioning review inside each category.
-- INTERVIEW: "Correlated vs normal subquery?" Correlated depends on the
--            outer query's current row; a normal one runs once.
-- ---------------------------------------------------------------------
SELECT p.product_id, p.product_name, p.category_id, p.unit_price
FROM   Products p
WHERE  p.unit_price > (SELECT AVG(p2.unit_price)
                       FROM   Products p2
                       WHERE  p2.category_id = p.category_id)
ORDER BY p.category_id, p.unit_price DESC
LIMIT 20;

-- ---------------------------------------------------------------------
-- IQ09  EXISTS / NOT EXISTS : customers who returned something
-- WHAT   : Customers having at least one approved return, then customers
--          with purchases but NO return.
-- WHY    : EXISTS stops at the first match - efficient for "is there any?"
--          questions. NOT EXISTS is NULL-safe, unlike NOT IN.
-- OUTPUT : two counts.
-- VALUE  : Separates customers with return behaviour for CX follow-up.
-- INTERVIEW: "EXISTS vs IN?" EXISTS checks existence per row; IN compares
--            against a list. EXISTS is safer with NULLs.
-- ---------------------------------------------------------------------
SELECT COUNT(*) AS customers_with_approved_return
FROM   Customers c
WHERE  EXISTS (SELECT 1
               FROM   Orders o
               JOIN   Order_Details d ON d.order_id = o.order_id
               JOIN   Returns r       ON r.order_detail_id = d.order_detail_id
               WHERE  o.customer_id = c.customer_id AND r.return_status = 'Approved');

SELECT COUNT(*) AS buyers_without_any_return
FROM   Customers c
WHERE  EXISTS (SELECT 1 FROM Orders o WHERE o.customer_id = c.customer_id AND o.order_status = 'Completed')
  AND  NOT EXISTS (SELECT 1
                   FROM   Orders o
                   JOIN   Order_Details d ON d.order_id = o.order_id
                   JOIN   Returns r       ON r.order_detail_id = d.order_detail_id
                   WHERE  o.customer_id = c.customer_id);

-- ---------------------------------------------------------------------
-- IQ10  CASE : price bands for products
-- WHAT   : Labels each product Budget / Mid-range / Premium / Luxury and
--          counts products per band.
-- WHY    : CASE is SQL's if/else - it creates business categories on the fly.
-- OUTPUT : 4 rows.
-- VALUE  : Shows how the catalogue is spread across price tiers.
-- INTERVIEW: "Can CASE be used in ORDER BY / GROUP BY?" Yes, anywhere an
--            expression is allowed.
-- ---------------------------------------------------------------------
SELECT CASE WHEN unit_price <  500   THEN '1. Budget (< 500)'
            WHEN unit_price <  3000  THEN '2. Mid-range (500-2,999)'
            WHEN unit_price <  20000 THEN '3. Premium (3,000-19,999)'
            ELSE                          '4. Luxury (20,000+)' END AS price_band,
       COUNT(*)              AS products,
       ROUND(AVG(unit_price), 2) AS avg_price
FROM   Products
GROUP BY price_band
ORDER BY price_band;

-- ---------------------------------------------------------------------
-- IQ11  UNION vs UNION ALL
-- WHAT   : (a) one list of every city we know (customers + stores)
--          (b) one timeline of "money events": sales and approved refunds.
-- WHY    : UNION removes duplicates (slower - needs a sort/dedupe);
--          UNION ALL keeps everything (faster, use when no overlap).
-- OUTPUT : 12 cities; then a month-by-month sales vs refunds feed.
-- VALUE  : Combining two sources into one report.
-- INTERVIEW: "UNION vs UNION ALL?" UNION de-duplicates, UNION ALL doesn't.
-- ---------------------------------------------------------------------
SELECT city FROM Customers
UNION
SELECT city FROM Stores
ORDER BY city;

SELECT month_key, event_type, ROUND(SUM(amount), 2) AS amount
FROM (
    SELECT DATE_FORMAT(order_date, '%Y-%m') AS month_key, 'Sales' AS event_type, order_total AS amount
    FROM   vw_order_totals WHERE order_status = 'Completed'
    UNION ALL
    SELECT DATE_FORMAT(return_date, '%Y-%m'), 'Refunds', -refund_amount
    FROM   Returns WHERE return_status = 'Approved'
) money_events
GROUP BY month_key, event_type
ORDER BY month_key, event_type
LIMIT 12;

-- ---------------------------------------------------------------------
-- IQ12  Date functions : orders by quarter and weekday
-- WHAT   : Orders and revenue per year-quarter; then per weekday.
-- WHY    : YEAR(), QUARTER(), DAYNAME(), DATE_FORMAT() convert one datetime
--          column into reporting buckets.
-- OUTPUT : 8 quarters; 7 weekdays.
-- VALUE  : Detects seasonality and weekly rhythm for staffing.
-- INTERVIEW: "How do you get the month name from a date?" MONTHNAME() or
--            DATE_FORMAT(date, '%M').
-- ---------------------------------------------------------------------
SELECT YEAR(order_date) AS yr, QUARTER(order_date) AS qtr,
       COUNT(*) AS orders, ROUND(SUM(order_total), 0) AS revenue
FROM   vw_order_totals
WHERE  order_status = 'Completed'
GROUP BY YEAR(order_date), QUARTER(order_date)
ORDER BY yr, qtr;

SELECT DAYNAME(order_date) AS weekday, COUNT(*) AS orders, ROUND(AVG(order_total), 0) AS avg_order_value
FROM   vw_order_totals
WHERE  order_status = 'Completed'
GROUP BY DAYNAME(order_date), DAYOFWEEK(order_date)
ORDER BY DAYOFWEEK(order_date);

-- ---------------------------------------------------------------------
-- IQ13  DATEDIFF / TIMESTAMPDIFF : customer tenure and age
-- WHAT   : Days between registration and first order; age in years.
-- WHY    : Date arithmetic turns two dates into a business metric.
-- OUTPUT : 10 customers.
-- VALUE  : "Time to first purchase" is a key onboarding KPI.
-- INTERVIEW: "DATEDIFF vs TIMESTAMPDIFF?" DATEDIFF returns days only;
--            TIMESTAMPDIFF lets you choose the unit (MONTH, YEAR...).
-- ---------------------------------------------------------------------
SELECT c.customer_id,
       c.registration_date,
       MIN(DATE(o.order_date))                                       AS first_order,
       DATEDIFF(MIN(DATE(o.order_date)), c.registration_date)        AS days_to_first_order,
       TIMESTAMPDIFF(YEAR, c.date_of_birth, '2025-12-31')            AS age_years
FROM   Customers c
JOIN   Orders o ON o.customer_id = c.customer_id
GROUP BY c.customer_id, c.registration_date, c.date_of_birth
ORDER BY c.customer_id
LIMIT 10;

-- ---------------------------------------------------------------------
-- IQ14  String functions : build labels, extract e-mail domain
-- WHAT   : Upper-case full name, name length and the e-mail domain.
-- WHY    : CONCAT, UPPER, LENGTH and SUBSTRING_INDEX clean and reshape text.
-- OUTPUT : 10 rows.
-- VALUE  : Data cleaning and simple parsing before analysis.
-- INTERVIEW: "How do you split text on a delimiter?" SUBSTRING_INDEX(str,
--            delim, n) or, in MySQL 8, REGEXP_SUBSTR.
-- ---------------------------------------------------------------------
SELECT customer_id,
       UPPER(CONCAT(first_name, ' ', last_name))   AS full_name,
       LENGTH(CONCAT(first_name, last_name))       AS name_length,
       SUBSTRING_INDEX(email, '@', -1)             AS email_domain,
       LEFT(COALESCE(phone, ''), 3)                AS phone_prefix
FROM   Customers
LIMIT 10;

-- ---------------------------------------------------------------------
-- IQ15  NULL handling : COALESCE, IFNULL, NULLIF
-- WHAT   : Replaces missing phone/date of birth with readable labels, and
--          shows safe division with NULLIF.
-- WHY    : NULL breaks concatenation and arithmetic; COALESCE returns the
--          first non-NULL value; NULLIF(x,0) avoids "divide by zero".
-- OUTPUT : 10 customers.
-- VALUE  : Clean reports for business users (no raw NULLs on screen).
-- INTERVIEW: "COALESCE vs IFNULL?" IFNULL takes 2 arguments; COALESCE takes
--            any number and is ANSI standard.
-- ---------------------------------------------------------------------
SELECT c.customer_id,
       COALESCE(c.phone, 'Not provided')                            AS phone,
       IFNULL(DATE_FORMAT(c.date_of_birth, '%d-%b-%Y'), 'Unknown')   AS date_of_birth,
       ROUND(v.completed_orders / NULLIF(DATEDIFF('2025-12-31', c.registration_date) / 30.0, 0), 3) AS orders_per_month
FROM   Customers c
JOIN   vw_customer_360 v ON v.customer_id = c.customer_id
WHERE  c.phone IS NULL OR c.date_of_birth IS NULL
LIMIT 10;
