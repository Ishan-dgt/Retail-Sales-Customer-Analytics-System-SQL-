-- =====================================================================
-- queries/business_analysis.sql        (33 business questions)
-- B01-B15 : the 15 required questions        B16-B33 : advanced extras
-- Format per query: QUESTION / HOW (SQL concept) / WHY IT MATTERS /
--                   INTERVIEW QUESTION
-- Definitions (see views/create_views.sql):
--   Revenue = line_total of COMPLETED orders | Net revenue = revenue -
--   approved refunds | Profit = revenue - quantity * cost_price
-- Run in ONE session (uses @as_of = last date in the data).
-- =====================================================================
USE retail_bi;
SET @as_of = (SELECT DATE(MAX(order_date)) FROM Orders);

-- =====================================================================
-- SECTION 1 : THE 15 REQUIRED QUESTIONS
-- =====================================================================

-- ---------------------------------------------------------------------
-- B01  What is the total revenue generated?
-- HOW    : SUM over the sales fact view; refunds and cancelled / pending
--          orders are shown separately so nobody mixes definitions.
-- WHY    : The single most-quoted business number must have ONE definition.
-- INTERVIEW: "Should cancelled orders count as revenue?" No - no sale
--            happened. Pending orders are not revenue until completed.
-- ---------------------------------------------------------------------
SELECT ROUND((SELECT SUM(revenue) FROM vw_sales_fact), 2)                                         AS gross_revenue,
       ROUND((SELECT SUM(refund_amount) FROM Returns WHERE return_status = 'Approved'), 2)        AS approved_refunds,
       ROUND((SELECT SUM(revenue) FROM vw_sales_fact)
           - (SELECT SUM(refund_amount) FROM Returns WHERE return_status = 'Approved'), 2)        AS net_revenue,
       ROUND((SELECT SUM(order_total) FROM vw_order_totals WHERE order_status = 'Cancelled'), 2)  AS cancelled_order_value_excluded,
       ROUND((SELECT SUM(profit) FROM vw_sales_fact), 2)                                          AS gross_profit;

-- ---------------------------------------------------------------------
-- B02  Which products generate the highest revenue?
-- HOW    : GROUP BY product on the fact view, ORDER BY revenue, LIMIT 10.
-- WHY    : Shows where the money comes from; also compares with units.
-- INTERVIEW: "Why can the top product by revenue differ from the top by
--            units?" Price differs - a laptop earns more per unit than a
--            biscuit pack.
-- ---------------------------------------------------------------------
SELECT product_name, category, SUM(quantity) AS units_sold,
       ROUND(SUM(revenue), 0) AS revenue,
       ROUND(100 * SUM(revenue) / (SELECT SUM(revenue) FROM vw_sales_fact), 1) AS pct_of_total
FROM   vw_sales_fact
GROUP BY product_id, product_name, category
ORDER BY revenue DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- B03  Who are the top 10 customers by spending?
-- HOW    : vw_customer_360 already holds lifetime revenue per customer.
-- WHY    : These customers deserve personal service / loyalty rewards.
-- INTERVIEW: "How would you avoid ties hiding the 10th customer?" Use
--            DENSE_RANK() / add a tie-breaker column in ORDER BY.
-- ---------------------------------------------------------------------
SELECT customer_id, customer_name, city, completed_orders, lifetime_revenue, avg_order_value, last_order_date
FROM   vw_customer_360
ORDER BY lifetime_revenue DESC, customer_id
LIMIT 10;

-- ---------------------------------------------------------------------
-- B04  What are the monthly and yearly sales trends?
-- HOW    : GROUP BY year, then GROUP BY month (view vw_monthly_revenue).
-- WHY    : Reveals growth and seasonality. Net revenue includes refunds.
-- INTERVIEW: "What does WITH ROLLUP do?" Adds subtotal/grand-total rows.
-- ---------------------------------------------------------------------
SELECT COALESCE(yr, 'ALL YEARS') AS year,
       SUM(orders) AS orders, ROUND(SUM(revenue), 0) AS revenue,
       ROUND(SUM(refunds), 0) AS refunds, ROUND(SUM(net_revenue), 0) AS net_revenue
FROM  (SELECT LEFT(order_month, 4) AS yr, orders, revenue, refunds, net_revenue FROM vw_monthly_revenue) m
GROUP BY yr WITH ROLLUP;

SELECT order_month, orders, customers, ROUND(revenue, 0) AS revenue, ROUND(net_revenue, 0) AS net_revenue, avg_order_value
FROM   vw_monthly_revenue
ORDER BY order_month;

-- ---------------------------------------------------------------------
-- B05  Which product categories are most profitable?
-- HOW    : profit = line_total - qty*cost; margin % = profit / revenue.
--          WITH ROLLUP adds a grand-total row.
-- WHY    : High revenue is not the same as high profit (laptops sell a lot
--          but at thin margins).
-- INTERVIEW: "Revenue vs profit vs margin?" Margin % = profit / revenue.
-- ---------------------------------------------------------------------
SELECT COALESCE(category, 'TOTAL') AS category,
       ROUND(SUM(revenue), 0) AS revenue,
       ROUND(SUM(profit), 0)  AS profit,
       ROUND(100 * SUM(profit) / SUM(revenue), 1) AS margin_pct
FROM   vw_sales_fact
GROUP BY category WITH ROLLUP
ORDER BY (category IS NULL), profit DESC;

SELECT category, sub_category, ROUND(SUM(revenue), 0) AS revenue, ROUND(SUM(profit), 0) AS profit,
       ROUND(100 * SUM(profit) / SUM(revenue), 1) AS margin_pct
FROM   vw_sales_fact
GROUP BY category, sub_category
ORDER BY profit DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- B06  Which stores generate the highest revenue?
-- HOW    : GROUP BY store + RANK() window function.
-- WHY    : Decides where to invest, whom to reward, which to review.
-- INTERVIEW: "RANK vs ROW_NUMBER for a leaderboard?" RANK shows ties fairly.
-- ---------------------------------------------------------------------
SELECT RANK() OVER (ORDER BY SUM(revenue) DESC) AS store_rank,
       store_name, region, COUNT(DISTINCT order_id) AS orders,
       ROUND(SUM(revenue), 0) AS revenue, ROUND(SUM(profit), 0) AS profit
FROM   vw_sales_fact
GROUP BY store_id, store_name, region
ORDER BY store_rank;

-- ---------------------------------------------------------------------
-- B07  What is the average order value (AOV)?
-- HOW    : AVG of per-order totals - NOT AVG of line values.
-- WHY    : AOV is a lever for marketing (bundles, free-shipping thresholds).
-- INTERVIEW: "Why is AVG(line_total) a wrong AOV?" It averages lines, not
--            orders, so it understates basket value.
-- ---------------------------------------------------------------------
SELECT 'All orders' AS segment, COUNT(*) AS orders, ROUND(AVG(order_total), 2) AS avg_order_value
FROM   vw_order_totals WHERE order_status = 'Completed'
UNION ALL
SELECT CONCAT('Channel: ', sales_channel), COUNT(*), ROUND(AVG(order_total), 2)
FROM   vw_order_totals WHERE order_status = 'Completed' GROUP BY sales_channel
UNION ALL
SELECT CONCAT('Year: ', yr), COUNT(*), ROUND(AVG(order_total), 2)
FROM  (SELECT YEAR(order_date) AS yr, order_total FROM vw_order_totals WHERE order_status = 'Completed') y
GROUP BY yr;

-- ---------------------------------------------------------------------
-- B08  Which customers have not purchased recently?
-- HOW    : DATEDIFF between @as_of and last order; filter > 90 days.
-- WHY    : Win-back campaigns - the most valuable lapsed customers first.
-- INTERVIEW: "Why not CURDATE()?" The data ends on 2025-12-31; CURDATE()
--            would make every customer look lapsed and results would change
--            daily. A fixed as-of date makes the analysis reproducible.
-- ---------------------------------------------------------------------
SELECT COUNT(*) AS customers_inactive_90_days,
       ROUND(SUM(lifetime_revenue), 0) AS their_historic_revenue
FROM   vw_customer_360
WHERE  completed_orders > 0 AND days_since_last_order > 90;

SELECT customer_id, customer_name, city, completed_orders, lifetime_revenue, last_order_date, days_since_last_order
FROM   vw_customer_360
WHERE  completed_orders > 0 AND days_since_last_order > 90
ORDER BY lifetime_revenue DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- B09  What is the customer retention rate?
-- HOW    : (a) yearly - % of 2024 buyers who bought again in 2025
--          (b) monthly - % of customers active in month M who are active
--          again in month M+1 (self LEFT JOIN on the next month).
-- WHY    : Retention is cheaper to improve than acquisition.
-- INTERVIEW: "Formula for retention rate?" (customers at end of period
--            that existed at the start) / (customers at start).
-- ---------------------------------------------------------------------
SELECT COUNT(DISTINCT c24.customer_id)                                         AS buyers_2024,
       COUNT(DISTINCT c25.customer_id)                                         AS also_bought_2025,
       ROUND(100 * COUNT(DISTINCT c25.customer_id) / COUNT(DISTINCT c24.customer_id), 1) AS yearly_retention_pct
FROM  (SELECT DISTINCT customer_id FROM Orders WHERE order_status = 'Completed' AND YEAR(order_date) = 2024) c24
LEFT JOIN (SELECT DISTINCT customer_id FROM Orders WHERE order_status = 'Completed' AND YEAR(order_date) = 2025) c25
       ON c25.customer_id = c24.customer_id;

WITH act AS (
    SELECT DISTINCT customer_id, CAST(DATE_FORMAT(order_date, '%Y-%m-01') AS DATE) AS m
    FROM   Orders WHERE order_status = 'Completed'
)
SELECT DATE_FORMAT(a.m, '%Y-%m') AS month, COUNT(*) AS active_customers,
       COUNT(n.customer_id) AS active_again_next_month,
       ROUND(100 * COUNT(n.customer_id) / COUNT(*), 1) AS month_to_month_retention_pct
FROM   act a
LEFT JOIN act n ON n.customer_id = a.customer_id AND n.m = DATE_ADD(a.m, INTERVAL 1 MONTH)
WHERE  a.m < '2025-12-01'
GROUP BY a.m
ORDER BY a.m;

-- ---------------------------------------------------------------------
-- B10  Which products have the highest return rates?
-- HOW    : approved returned units / units sold (view vw_product_performance).
--          Only products with 50+ units sold, so tiny samples don't mislead.
-- WHY    : High returns = quality, sizing or description problems.
-- INTERVIEW: "Why filter on minimum volume?" 1 return of 2 sales = 50% but
--            statistically meaningless.
-- ---------------------------------------------------------------------
SELECT product_name, category, units_sold, units_returned, return_rate_pct
FROM   vw_product_performance
WHERE  units_sold >= 50
ORDER BY return_rate_pct DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- B11  What is the month-over-month revenue growth?
-- HOW    : LAG() on the monthly view.
-- WHY    : Early-warning signal; compare with YoY to avoid seasonality traps.
-- INTERVIEW: "Why can MoM be misleading?" Festive spikes and a quiet January
--            create large swings that are not real trend changes.
-- ---------------------------------------------------------------------
SELECT order_month, ROUND(revenue, 0) AS revenue,
       ROUND(100 * (revenue - LAG(revenue) OVER (ORDER BY order_month))
                 / LAG(revenue) OVER (ORDER BY order_month), 1) AS mom_growth_pct
FROM   vw_monthly_revenue
ORDER BY order_month;

-- ---------------------------------------------------------------------
-- B12  Who are the repeat customers?
-- HOW    : HAVING COUNT(*) >= 2; plus share of revenue they bring.
-- WHY    : Repeat buyers are the profit engine; one-time buyers are the
--          retention opportunity.
-- INTERVIEW: "How do you define a repeat customer?" 2+ completed orders.
-- ---------------------------------------------------------------------
SELECT CASE WHEN completed_orders = 0 THEN '0 - never bought'
            WHEN completed_orders = 1 THEN '1 - one-time buyer'
            WHEN completed_orders BETWEEN 2 AND 4 THEN '2-4 - repeat'
            ELSE '5+ - loyal' END AS customer_type,
       COUNT(*) AS customers,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)               AS pct_of_customers,
       ROUND(SUM(lifetime_revenue), 0)                                AS revenue,
       ROUND(100 * SUM(lifetime_revenue) / SUM(SUM(lifetime_revenue)) OVER (), 1) AS pct_of_revenue
FROM   vw_customer_360
GROUP BY customer_type
ORDER BY customer_type;

SELECT customer_id, customer_name, completed_orders, lifetime_revenue
FROM   vw_customer_360 WHERE completed_orders >= 2
ORDER BY completed_orders DESC, lifetime_revenue DESC LIMIT 10;

-- ---------------------------------------------------------------------
-- B13  Which products are underperforming?
-- HOW    : Compare each ACTIVE product's revenue with the average product in
--          the SAME category using AVG() OVER (PARTITION BY category).
--          Underperforming = below 40% of the category average.
-- WHY    : Candidates for promotion, repricing or range reduction.
-- INTERVIEW: "Why compare within category, not overall?" A cookie pack and
--            a laptop are not comparable.
-- ---------------------------------------------------------------------
SELECT product_name, category, units_sold, ROUND(revenue, 0) AS revenue,
       ROUND(cat_avg_revenue, 0) AS category_avg_revenue,
       ROUND(100 * revenue / cat_avg_revenue, 1) AS pct_of_category_avg
FROM  (SELECT p.*, AVG(revenue) OVER (PARTITION BY category) AS cat_avg_revenue
       FROM   vw_product_performance p WHERE is_active = 1) x
WHERE  revenue < 0.4 * cat_avg_revenue
ORDER BY pct_of_category_avg
LIMIT 15;

-- ---------------------------------------------------------------------
-- B14  What is the inventory turnover rate?
-- HOW    : Turnover = 2025 COGS / current stock value at cost.
--          Days of inventory = 365 / turnover.
-- WHY    : Low turnover = cash trapped in stock; high = risk of stock-outs.
-- CAVEAT : We only hold a stock SNAPSHOT (no daily history), so the textbook
--          "average inventory" is approximated by the closing snapshot.
-- INTERVIEW: "Formula?" Inventory turnover = COGS / average inventory value.
-- ---------------------------------------------------------------------
WITH cogs AS (
    SELECT category, SUM(cogs) AS cogs FROM vw_sales_fact WHERE order_year = 2025 GROUP BY category
),
stock AS (
    SELECT pc.category_name AS category, SUM(i.quantity_on_hand * p.cost_price) AS stock_value
    FROM   Inventory i
    JOIN   Products p   ON p.product_id = i.product_id
    JOIN   Categories sc ON sc.category_id = p.category_id
    JOIN   Categories pc ON pc.category_id = sc.parent_category_id
    GROUP BY pc.category_name
)
SELECT c.category, ROUND(c.cogs, 0) AS cogs_2025, ROUND(s.stock_value, 0) AS stock_value,
       ROUND(c.cogs / s.stock_value, 2) AS inventory_turnover_x,
       ROUND(365 / (c.cogs / s.stock_value), 0) AS days_of_inventory
FROM   cogs c JOIN stock s ON s.category = c.category
UNION ALL
SELECT 'ALL CATEGORIES', ROUND(SUM(c.cogs), 0), ROUND(SUM(s.stock_value), 0),
       ROUND(SUM(c.cogs) / SUM(s.stock_value), 2), ROUND(365 / (SUM(c.cogs) / SUM(s.stock_value)), 0)
FROM   cogs c JOIN stock s ON s.category = c.category;

-- ---------------------------------------------------------------------
-- B15  Which payment methods are most frequently used?
-- HOW    : COUNT and SUM per method on COMPLETED payments + share via a
--          window function; second query splits by channel.
-- WHY    : Drives payment-gateway cost negotiations and UPI/cash strategy.
-- INTERVIEW: "How do you compute % of total in SQL?" COUNT(*) / SUM(COUNT(*))
--            OVER ().
-- ---------------------------------------------------------------------
SELECT payment_method, COUNT(*) AS payments,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_of_payments,
       ROUND(SUM(amount), 0) AS value,
       ROUND(100 * SUM(amount) / SUM(SUM(amount)) OVER (), 1) AS pct_of_value
FROM   Payments WHERE payment_status = 'Completed'
GROUP BY payment_method
ORDER BY payments DESC;

SELECT o.sales_channel, p.payment_method, COUNT(*) AS payments
FROM   Payments p JOIN Orders o ON o.order_id = p.order_id
WHERE  p.payment_status = 'Completed'
GROUP BY o.sales_channel, p.payment_method
ORDER BY o.sales_channel, payments DESC;

-- =====================================================================
-- SECTION 2 : ADVANCED BUSINESS QUESTIONS
-- =====================================================================

-- ---------------------------------------------------------------------
-- B16  How do regions and sales channels compare?
-- HOW    : Conditional aggregation pivots channel into columns.
-- WHY    : Tells leadership whether online growth is region-specific.
-- INTERVIEW: "What is conditional aggregation?" SUM(CASE WHEN ... ) to
--            create columns from row values.
-- ---------------------------------------------------------------------
SELECT region,
       ROUND(SUM(revenue), 0) AS revenue,
       ROUND(SUM(CASE WHEN sales_channel = 'Online'   THEN revenue ELSE 0 END), 0) AS online_revenue,
       ROUND(SUM(CASE WHEN sales_channel = 'In-Store' THEN revenue ELSE 0 END), 0) AS instore_revenue,
       ROUND(100 * SUM(CASE WHEN sales_channel = 'Online' THEN revenue ELSE 0 END) / SUM(revenue), 1) AS online_share_pct
FROM   vw_sales_fact
GROUP BY region
ORDER BY revenue DESC;

-- ---------------------------------------------------------------------
-- B17  When do customers buy? (weekday and hour of day)
-- HOW    : DAYNAME(), HOUR() on the order timestamp.
-- WHY    : Staffing and promotion timing.
-- INTERVIEW: "Difference between DATE() and DATE_FORMAT()?" DATE() returns a
--            DATE value; DATE_FORMAT() returns formatted text.
-- ---------------------------------------------------------------------
SELECT DAYNAME(order_date) AS weekday, COUNT(DISTINCT order_id) AS orders, ROUND(SUM(revenue), 0) AS revenue
FROM   vw_sales_fact
GROUP BY DAYNAME(order_date), DAYOFWEEK(order_date)
ORDER BY DAYOFWEEK(order_date);

SELECT HOUR(order_date) AS hour_of_day, COUNT(DISTINCT order_id) AS orders
FROM   vw_sales_fact
GROUP BY HOUR(order_date)
ORDER BY orders DESC
LIMIT 5;

-- ---------------------------------------------------------------------
-- B18  Does discounting pay off?
-- HOW    : Group order lines by discount % and compare margin and basket.
-- WHY    : Discounts raise volume but eat margin - find the sweet spot.
-- INTERVIEW: "How would you test whether a discount causes more sales?"
--            A/B test; this query only shows association, not causation.
-- ---------------------------------------------------------------------
SELECT discount_pct, COUNT(*) AS order_lines, SUM(quantity) AS units,
       ROUND(AVG(quantity), 2) AS avg_units_per_line,
       ROUND(SUM(revenue), 0) AS revenue,
       ROUND(100 * SUM(profit) / SUM(revenue), 1) AS margin_pct
FROM   vw_sales_fact
GROUP BY discount_pct
ORDER BY discount_pct;

-- ---------------------------------------------------------------------
-- B19  Are we selling anything below cost?
-- HOW    : profit < 0 filter, grouped by category.
-- WHY    : Deep discounts on thin-margin goods (electronics) can create
--          losses.
-- INTERVIEW: "How do you find negative-margin sales?" Compute profit per
--            line and filter profit < 0.
-- ---------------------------------------------------------------------
SELECT category, COUNT(*) AS loss_making_lines, ROUND(SUM(profit), 0) AS total_loss,
       ROUND(100 * COUNT(*) / (SELECT COUNT(*) FROM vw_sales_fact f2 WHERE f2.category = f.category), 1) AS pct_of_category_lines
FROM   vw_sales_fact f
WHERE  profit < 0
GROUP BY category
ORDER BY total_loss;

-- ---------------------------------------------------------------------
-- B20  Who are the best sales employees, and who tops each store?
-- HOW    : Revenue per employee, RANK() within each store (PARTITION BY).
-- WHY    : Incentives and coaching; shows contribution differences.
-- INTERVIEW: "Rank within groups?" RANK() OVER (PARTITION BY store ORDER BY ..)
-- ---------------------------------------------------------------------
WITH emp_rev AS (
    SELECT e.employee_id, CONCAT(e.first_name, ' ', e.last_name) AS employee, e.job_title, s.store_name,
           COUNT(*) AS orders, ROUND(SUM(t.order_total), 0) AS revenue
    FROM   vw_order_totals t
    JOIN   Employees e ON e.employee_id = t.employee_id
    JOIN   Stores    s ON s.store_id    = t.store_id
    WHERE  t.order_status = 'Completed'
    GROUP BY e.employee_id, e.first_name, e.last_name, e.job_title, s.store_name
)
SELECT store_name, employee, job_title, orders, revenue, rank_in_store
FROM  (SELECT *, RANK() OVER (PARTITION BY store_name ORDER BY revenue DESC) AS rank_in_store FROM emp_rev) r
WHERE  rank_in_store = 1
ORDER BY revenue DESC;

-- ---------------------------------------------------------------------
-- B21  What is the best-selling product in each store?
-- HOW    : ROW_NUMBER() per store on units sold; keep rn = 1.
-- WHY    : Local assortment and stocking decisions.
-- INTERVIEW: "Top-N per group?" ROW_NUMBER() in a subquery/CTE, then filter.
-- ---------------------------------------------------------------------
WITH store_prod AS (
    SELECT store_name, product_name, SUM(quantity) AS units, ROUND(SUM(revenue), 0) AS revenue
    FROM   vw_sales_fact GROUP BY store_name, product_name
)
SELECT store_name, product_name, units, revenue
FROM  (SELECT *, ROW_NUMBER() OVER (PARTITION BY store_name ORDER BY units DESC, revenue DESC) AS rn FROM store_prod) x
WHERE  rn = 1
ORDER BY units DESC;

-- ---------------------------------------------------------------------
-- B22  Which acquisition channels bring the most valuable customers?
-- HOW    : LEFT JOIN customers to their lifetime metrics, group by channel.
-- WHY    : Marketing budget should follow revenue-per-customer, not just
--          sign-up counts.
-- INTERVIEW: "Why LEFT JOIN here?" To keep customers who never bought and
--            measure conversion honestly.
-- ---------------------------------------------------------------------
SELECT acquisition_channel,
       COUNT(*)                                                    AS customers,
       SUM(completed_orders > 0)                                   AS buyers,
       ROUND(100 * SUM(completed_orders > 0) / COUNT(*), 1)        AS conversion_pct,
       ROUND(SUM(lifetime_revenue), 0)                             AS revenue,
       ROUND(SUM(lifetime_revenue) / COUNT(*), 0)                  AS revenue_per_customer,
       ROUND(AVG(NULLIF(completed_orders, 0)), 1)                  AS avg_orders_per_buyer
FROM   vw_customer_360
GROUP BY acquisition_channel
ORDER BY revenue_per_customer DESC;

-- ---------------------------------------------------------------------
-- B23  New vs returning customer revenue by month
-- HOW    : ROW_NUMBER() marks each customer's first completed order (rn = 1
--          = "new"); everything after is "returning".
-- WHY    : A healthy business grows returning revenue steadily; a business
--          living on new customers is exposed to ad costs.
-- INTERVIEW: "How do you flag first orders?" ROW_NUMBER() PARTITION BY
--            customer ORDER BY date, then rn = 1.
-- ---------------------------------------------------------------------
WITH o AS (
    SELECT DATE_FORMAT(order_date, '%Y-%m') AS month, order_total,
           ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY order_date) AS rn
    FROM   vw_order_totals WHERE order_status = 'Completed'
)
SELECT month,
       ROUND(SUM(CASE WHEN rn = 1 THEN order_total ELSE 0 END), 0) AS new_customer_revenue,
       ROUND(SUM(CASE WHEN rn > 1 THEN order_total ELSE 0 END), 0) AS returning_customer_revenue,
       ROUND(100 * SUM(CASE WHEN rn > 1 THEN order_total ELSE 0 END) / SUM(order_total), 1) AS returning_share_pct
FROM   o
GROUP BY month
ORDER BY month;

-- ---------------------------------------------------------------------
-- B24  Which categories have the highest return rate and refund cost?
-- HOW    : Join Returns -> Order_Details -> Products -> Categories.
-- WHY    : Each return costs refund + handling; targets quality action.
-- INTERVIEW: "Return rate by value or by units?" Both - units show
--            frequency, value shows financial impact.
-- ---------------------------------------------------------------------
WITH sold AS (SELECT category, SUM(quantity) AS units, SUM(revenue) AS revenue FROM vw_sales_fact GROUP BY category),
ret AS (
    SELECT pc.category_name AS category, SUM(r.quantity_returned) AS units_returned, SUM(r.refund_amount) AS refunds
    FROM   Returns r
    JOIN   Order_Details d ON d.order_detail_id = r.order_detail_id
    JOIN   Products p ON p.product_id = d.product_id
    JOIN   Categories sc ON sc.category_id = p.category_id
    JOIN   Categories pc ON pc.category_id = sc.parent_category_id
    WHERE  r.return_status = 'Approved'
    GROUP BY pc.category_name
)
SELECT s.category, s.units AS units_sold, r.units_returned,
       ROUND(100 * r.units_returned / s.units, 2) AS return_rate_units_pct,
       ROUND(r.refunds, 0) AS refund_value,
       ROUND(100 * r.refunds / s.revenue, 2) AS refund_pct_of_revenue
FROM   sold s JOIN ret r ON r.category = s.category
ORDER BY return_rate_units_pct DESC;

-- ---------------------------------------------------------------------
-- B25  Why do customers return products?
-- HOW    : GROUP BY reason with % share (window SUM).
-- WHY    : "Size/Fit" points to size charts; "Defective" points to suppliers.
-- INTERVIEW: "How do you rank reasons by frequency?" COUNT + ORDER BY DESC.
-- ---------------------------------------------------------------------
SELECT return_reason, COUNT(*) AS returns, ROUND(SUM(refund_amount), 0) AS refund_value,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_of_returns
FROM   Returns
WHERE  return_status = 'Approved'
GROUP BY return_reason
ORDER BY returns DESC;

-- ---------------------------------------------------------------------
-- B26  What is the cancellation rate by store?
-- HOW    : Share of cancelled among finished orders (completed + cancelled);
--          pending orders are not final, so they are excluded.
-- WHY    : High cancellation = stock accuracy or fulfilment problems.
-- INTERVIEW: "Why exclude Pending?" Their outcome is unknown yet.
-- ---------------------------------------------------------------------
SELECT s.store_name,
       SUM(o.order_status = 'Cancelled') AS cancelled,
       COUNT(*)                          AS finished_orders,
       ROUND(100 * SUM(o.order_status = 'Cancelled') / COUNT(*), 1) AS cancellation_pct
FROM   Orders o JOIN Stores s ON s.store_id = o.store_id
WHERE  o.order_status IN ('Completed', 'Cancelled')
GROUP BY s.store_name
ORDER BY cancellation_pct DESC;

-- ---------------------------------------------------------------------
-- B27  Which age groups spend the most?
-- HOW    : TIMESTAMPDIFF for age, CASE for groups, NULL DOB -> 'Unknown'.
-- WHY    : Targeting and product assortment by age segment.
-- INTERVIEW: "How do you handle missing demographic data?" Keep it as an
--            explicit 'Unknown' group; don't silently drop it.
-- ---------------------------------------------------------------------
SELECT CASE WHEN c.date_of_birth IS NULL THEN 'Unknown'
            WHEN TIMESTAMPDIFF(YEAR, c.date_of_birth, @as_of) < 25 THEN '18-24'
            WHEN TIMESTAMPDIFF(YEAR, c.date_of_birth, @as_of) < 35 THEN '25-34'
            WHEN TIMESTAMPDIFF(YEAR, c.date_of_birth, @as_of) < 45 THEN '35-44'
            WHEN TIMESTAMPDIFF(YEAR, c.date_of_birth, @as_of) < 55 THEN '45-54'
            ELSE '55+' END AS age_group,
       COUNT(*) AS customers,
       ROUND(SUM(v.lifetime_revenue), 0) AS revenue,
       ROUND(SUM(v.lifetime_revenue) / COUNT(*), 0) AS revenue_per_customer
FROM   Customers c JOIN vw_customer_360 v ON v.customer_id = c.customer_id
GROUP BY age_group
ORDER BY age_group;

-- ---------------------------------------------------------------------
-- B28  How big is a typical basket?
-- HOW    : Average distinct items and units per order by channel + the
--          distribution of items per order.
-- WHY    : Cross-selling potential; baskets of 1 item = opportunity.
-- INTERVIEW: "Units vs line items?" Line items = distinct products; units
--            include quantity.
-- ---------------------------------------------------------------------
SELECT sales_channel, COUNT(*) AS orders, ROUND(AVG(line_items), 2) AS avg_items, ROUND(AVG(units), 2) AS avg_units,
       ROUND(AVG(order_total), 0) AS avg_order_value
FROM   vw_order_totals WHERE order_status = 'Completed'
GROUP BY sales_channel;

SELECT line_items AS items_in_basket, COUNT(*) AS orders,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_of_orders
FROM   vw_order_totals WHERE order_status = 'Completed'
GROUP BY line_items ORDER BY line_items;

-- ---------------------------------------------------------------------
-- B29  Which stores are the most productive per square foot? (2025)
-- HOW    : Revenue / store_size_sqft, ranked.
-- WHY    : Big stores are not automatically better; space efficiency
--          drives rent decisions.
-- INTERVIEW: "Why normalise a metric?" To compare different-sized units
--            fairly.
-- ---------------------------------------------------------------------
SELECT s.store_name, s.store_size_sqft, ROUND(SUM(f.revenue), 0) AS revenue_2025,
       ROUND(SUM(f.revenue) / s.store_size_sqft, 0) AS revenue_per_sqft,
       RANK() OVER (ORDER BY SUM(f.revenue) / s.store_size_sqft DESC) AS efficiency_rank
FROM   vw_sales_fact f JOIN Stores s ON s.store_id = f.store_id
WHERE  f.order_year = 2025
GROUP BY s.store_id, s.store_name, s.store_size_sqft
ORDER BY efficiency_rank;

-- ---------------------------------------------------------------------
-- B30  How strong is the festive (Oct-Nov) uplift?
-- HOW    : Average monthly revenue in Oct-Nov vs the other months, per year.
-- WHY    : Informs inventory build-up and hiring before the season.
-- NOTE   : 2024 includes the business ramp-up, so 2025 is the cleaner read.
-- INTERVIEW: "How would you separate seasonality from growth?" Compare to
--            the same period last year, or use a seasonal index.
-- ---------------------------------------------------------------------
SELECT LEFT(order_month, 4) AS year,
       ROUND(AVG(CASE WHEN RIGHT(order_month, 2) IN ('10', '11') THEN revenue END), 0) AS avg_festive_month,
       ROUND(AVG(CASE WHEN RIGHT(order_month, 2) NOT IN ('10', '11') THEN revenue END), 0) AS avg_other_month,
       ROUND(100 * (AVG(CASE WHEN RIGHT(order_month, 2) IN ('10', '11') THEN revenue END)
                  / AVG(CASE WHEN RIGHT(order_month, 2) NOT IN ('10', '11') THEN revenue END) - 1), 1) AS festive_uplift_pct
FROM   vw_monthly_revenue
GROUP BY LEFT(order_month, 4);

-- ---------------------------------------------------------------------
-- B31  Revenue forecasting indicators
-- HOW    : (a) 3-month moving average  (b) trailing-12-month YoY growth
--          (2025 vs 2024)  (c) a transparent "seasonal-naive" indicator for
--          the next month: same month last year x (1 + YoY growth).
-- WHY    : A quick planning number that a manager can verify by hand.
--          We use 12-month growth (not 3-month) because the festive spike
--          would badly distort a short-window growth rate.
-- LIMIT  : This is an INDICATOR, not a statistical forecast (no
--          confidence interval, no trend/seasonality model).
-- INTERVIEW: "What is a naive forecast?" Using last period's (or last
--            season's) value as the prediction - the baseline every real
--            model must beat.
-- ---------------------------------------------------------------------
WITH m AS (
    SELECT order_month, revenue,
           AVG(revenue) OVER (ORDER BY order_month ROWS BETWEEN 2 PRECEDING AND CURRENT ROW) AS ma_3m
    FROM   vw_monthly_revenue
),
yoy AS (
    SELECT 100 * (SUM(CASE WHEN order_month >= '2025-01' THEN revenue END)
                / SUM(CASE WHEN order_month <  '2025-01' THEN revenue END) - 1) AS trailing_12m_yoy_pct
    FROM   vw_monthly_revenue
)
SELECT ROUND((SELECT ma_3m FROM m WHERE order_month = '2025-12'), 0)                     AS moving_avg_last_3_months,
       ROUND(yoy.trailing_12m_yoy_pct, 1)                                                AS trailing_12m_yoy_growth_pct,
       ROUND((SELECT revenue FROM vw_monthly_revenue WHERE order_month = '2025-01')
             * (1 + yoy.trailing_12m_yoy_pct / 100), 0)                                  AS seasonal_naive_indicator_jan_2026
FROM   yoy;

-- ---------------------------------------------------------------------
-- B32  Which products are bought together? (market-basket analysis)
-- HOW    : Self-join Order_Details on order_id with product_id < product_id
--          so each pair appears once; count orders containing both.
-- WHY    : Bundles, shelf placement and "customers also bought" widgets.
-- INTERVIEW: "Why d1.product_id < d2.product_id?" Avoids (A,B) and (B,A)
--            duplicates and pairing a product with itself.
-- ---------------------------------------------------------------------
SELECT p1.product_name AS product_a, p2.product_name AS product_b, COUNT(*) AS orders_together,
       ROUND(100 * COUNT(*) / (SELECT COUNT(*) FROM Orders WHERE order_status = 'Completed'), 2) AS pct_of_all_orders
FROM   Order_Details d1
JOIN   Order_Details d2 ON d2.order_id = d1.order_id AND d2.product_id > d1.product_id
JOIN   Orders        o  ON o.order_id = d1.order_id AND o.order_status = 'Completed'
JOIN   Products      p1 ON p1.product_id = d1.product_id
JOIN   Products      p2 ON p2.product_id = d2.product_id
GROUP BY d1.product_id, d2.product_id, p1.product_name, p2.product_name
ORDER BY orders_together DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- B33  Revenue by state with share of total
-- HOW    : Group by store state; window SUM() gives each state's share.
-- WHY    : Regional strategy and logistics planning.
-- INTERVIEW: "SUM(SUM(x)) OVER ()?" The inner SUM is the GROUP BY aggregate,
--            the outer is a window function over those grouped rows.
-- ---------------------------------------------------------------------
SELECT s.state, COUNT(DISTINCT f.store_id) AS stores, ROUND(SUM(f.revenue), 0) AS revenue,
       ROUND(100 * SUM(f.revenue) / SUM(SUM(f.revenue)) OVER (), 1) AS pct_of_total
FROM   vw_sales_fact f JOIN Stores s ON s.store_id = f.store_id
GROUP BY s.state
ORDER BY revenue DESC;
