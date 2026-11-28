-- =====================================================================
-- queries/advanced_queries.sql   (Advanced SQL + Advanced Analytical Features)
-- Concepts: CTEs, recursive CTEs, window functions (RANK, DENSE_RANK,
--           ROW_NUMBER, NTILE, LAG, LEAD, SUM/AVG OVER), running totals,
--           moving averages, RFM, CLV, cohort retention, churn, ABC analysis
--
-- Run the whole file in ONE session: the user variable @as_of below is used
-- by several queries.  @as_of = last date in the data (2025-12-31), so every
-- "days since" figure is reproducible (we never use CURDATE()).
-- =====================================================================
USE retail_bi;
SET @as_of = (SELECT DATE(MAX(order_date)) FROM Orders);
SELECT @as_of AS analysis_as_of_date;

-- =====================================================================
-- PART A - TIME-SERIES ANALYSIS
-- =====================================================================

-- ---------------------------------------------------------------------
-- AQ01  Monthly revenue + running total + 3-month moving average
-- WHAT   : Revenue per month, cumulative revenue, and the average of the
--          current + previous 2 months.
-- WHY    : SUM() OVER (ORDER BY ...) gives a running total; a frame clause
--          (ROWS BETWEEN 2 PRECEDING AND CURRENT ROW) gives a moving
--          average that smooths out noise.
-- LOGIC  : Monthly numbers jump around (festive spikes). A moving average
--          shows the underlying direction.
-- OUTPUT : 24 rows (Jan-2024 .. Dec-2025).
-- INTERVIEW: "What is a window function?" A function that calculates over
--            a set of related rows WITHOUT collapsing them like GROUP BY.
-- ---------------------------------------------------------------------
WITH monthly AS (
    SELECT order_month, COUNT(DISTINCT order_id) AS orders, SUM(revenue) AS revenue
    FROM   vw_sales_fact
    GROUP BY order_month
)
SELECT order_month,
       orders,
       ROUND(revenue, 0)                                                        AS revenue,
       ROUND(SUM(revenue) OVER (ORDER BY order_month), 0)                       AS running_total,
       ROUND(AVG(revenue) OVER (ORDER BY order_month
                                ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 0)   AS moving_avg_3m
FROM   monthly
ORDER BY order_month;

-- ---------------------------------------------------------------------
-- AQ02  Month-over-month (MoM) growth with LAG
-- WHAT   : Compares each month with the previous one.
-- WHY    : LAG(col, 1) reads the value from the previous row (ordered by
--          month) without a self join.
-- LOGIC  : MoM % = (this month - last month) / last month * 100.
--          NULLIF avoids division by zero.
-- OUTPUT : 24 rows; the first month has NULL growth (no previous month).
-- INTERVIEW: "LAG vs LEAD?" LAG looks backward, LEAD looks forward.
-- ---------------------------------------------------------------------
WITH monthly AS (
    SELECT order_month, SUM(revenue) AS revenue FROM vw_sales_fact GROUP BY order_month
)
SELECT order_month,
       ROUND(revenue, 0)                                              AS revenue,
       ROUND(LAG(revenue) OVER (ORDER BY order_month), 0)             AS prev_month_revenue,
       ROUND(100 * (revenue - LAG(revenue) OVER (ORDER BY order_month))
                 / NULLIF(LAG(revenue) OVER (ORDER BY order_month), 0), 1) AS mom_growth_pct
FROM   monthly
ORDER BY order_month;

-- ---------------------------------------------------------------------
-- AQ03  Year-over-year (YoY) growth
-- WHAT   : (a) each month vs the SAME month last year  (b) whole-year totals
-- WHY    : LAG(revenue, 12) jumps back 12 rows = 12 months (valid because the
--          series has no missing months).  YoY removes seasonality.
-- LOGIC  : YoY % = (this month - same month last year) / same month last year.
-- OUTPUT : 2024 months have NULL YoY (no 2023 data); 2025 months show growth.
-- INTERVIEW: "Why prefer YoY over MoM for seasonal businesses?" MoM mixes
--            seasonality with real growth (Diwali vs January).
-- ---------------------------------------------------------------------
WITH monthly AS (
    SELECT order_month, SUM(revenue) AS revenue FROM vw_sales_fact GROUP BY order_month
)
SELECT order_month,
       ROUND(revenue, 0)                                   AS revenue,
       ROUND(LAG(revenue, 12) OVER (ORDER BY order_month), 0) AS same_month_last_year,
       ROUND(100 * (revenue - LAG(revenue, 12) OVER (ORDER BY order_month))
                 / NULLIF(LAG(revenue, 12) OVER (ORDER BY order_month), 0), 1) AS yoy_growth_pct
FROM   monthly
ORDER BY order_month;

WITH yearly AS (
    SELECT order_year, COUNT(DISTINCT order_id) AS orders, COUNT(DISTINCT customer_id) AS customers,
           SUM(revenue) AS revenue, SUM(profit) AS profit
    FROM   vw_sales_fact GROUP BY order_year
)
SELECT order_year, orders, customers,
       ROUND(revenue, 0) AS revenue,
       ROUND(100 * profit / revenue, 1) AS gross_margin_pct,
       ROUND(100 * (revenue - LAG(revenue) OVER (ORDER BY order_year))
                 / LAG(revenue) OVER (ORDER BY order_year), 1) AS yoy_revenue_growth_pct
FROM   yearly;

-- ---------------------------------------------------------------------
-- AQ04  Sales trend: 7-day moving average of DAILY revenue (last 30 days)
-- WHAT   : Daily revenue and its 7-day moving average.
-- WHY    : Daily data is noisy (weekends, one big laptop sale). A 7-day
--          window removes the weekday effect.
-- OUTPUT : 30 rows.
-- ---------------------------------------------------------------------
WITH daily AS (
    SELECT order_day, SUM(revenue) AS revenue FROM vw_sales_fact GROUP BY order_day
)
SELECT order_day, ROUND(revenue, 0) AS daily_revenue,
       ROUND(AVG(revenue) OVER (ORDER BY order_day ROWS BETWEEN 6 PRECEDING AND CURRENT ROW), 0) AS moving_avg_7d
FROM   daily
WHERE  order_day > DATE_SUB(@as_of, INTERVAL 30 DAY)
ORDER BY order_day;

-- =====================================================================
-- PART B - CUSTOMER ANALYTICS
-- =====================================================================

-- ---------------------------------------------------------------------
-- AQ05  RFM CUSTOMER SEGMENTATION  (Recency, Frequency, Monetary)
-- WHAT   : Scores each buying customer 1-5 on three questions:
--          R = how recently did they buy?   (fewer days = better)
--          F = how often do they buy?        (more orders = better)
--          M = how much do they spend?       (more money = better)
--          and then names a segment (Champions, At Risk, ...).
-- WHY    : NTILE(5) splits customers into 5 equal groups (quintiles).
--          Frequency has many ties (lots of 1- and 2-order customers), and
--          NTILE would split ties arbitrarily, so we score F with fixed
--          bands instead - a deliberate, explainable design decision.
-- LOGIC  : Marketing should treat a Champion (recent, frequent, big
--          spender) very differently from an At-Risk customer who used to
--          buy often but has gone quiet.
-- OUTPUT : (1) segment summary  (2) top 15 customers with scores.
-- INTERVIEW: "Why NTILE for R and M but bands for F?" Ties. NTILE assigns
--            tied values to different buckets, which is unfair to customers
--            with identical order counts.
-- ---------------------------------------------------------------------
WITH rfm_base AS (
    SELECT customer_id,
           DATEDIFF(@as_of, MAX(DATE(order_date))) AS recency_days,
           COUNT(*)                                AS frequency,
           ROUND(SUM(order_total), 2)              AS monetary
    FROM   vw_order_totals
    WHERE  order_status = 'Completed'
    GROUP BY customer_id
),
rfm_scored AS (
    SELECT *,
           NTILE(5) OVER (ORDER BY recency_days DESC) AS r_score,   -- DESC: smallest days -> score 5
           CASE WHEN frequency >= 9 THEN 5 WHEN frequency >= 5 THEN 4
                WHEN frequency >= 3 THEN 3 WHEN frequency = 2  THEN 2 ELSE 1 END AS f_score,
           NTILE(5) OVER (ORDER BY monetary ASC)      AS m_score
    FROM   rfm_base
),
rfm_segments AS (
    SELECT *,
           CASE
             WHEN r_score >= 4 AND f_score >= 4 AND m_score >= 4 THEN 'Champions'
             WHEN r_score <= 2 AND f_score >= 4                   THEN 'Cant Lose Them'
             WHEN f_score >= 4 AND r_score >= 3                   THEN 'Loyal Customers'
             WHEN r_score <= 2 AND f_score >= 3                   THEN 'At Risk'
             WHEN r_score >= 4 AND f_score = 1                    THEN 'New Customers'
             WHEN r_score >= 4 AND f_score BETWEEN 2 AND 3        THEN 'Potential Loyalists'
             WHEN r_score <= 2 AND f_score <= 2                   THEN 'Hibernating'
             ELSE 'Need Attention'
           END AS segment
    FROM   rfm_scored
)
SELECT segment,
       COUNT(*)                                          AS customers,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)  AS pct_of_customers,
       ROUND(AVG(recency_days), 0)                       AS avg_recency_days,
       ROUND(AVG(frequency), 1)                          AS avg_orders,
       ROUND(AVG(monetary), 0)                           AS avg_spend,
       ROUND(100 * SUM(monetary) / SUM(SUM(monetary)) OVER (), 1) AS pct_of_revenue
FROM   rfm_segments
GROUP BY segment
ORDER BY pct_of_revenue DESC;

-- (2) the same logic, customer level - top 15 by monetary value
WITH rfm_base AS (
    SELECT customer_id, DATEDIFF(@as_of, MAX(DATE(order_date))) AS recency_days,
           COUNT(*) AS frequency, ROUND(SUM(order_total), 2) AS monetary
    FROM   vw_order_totals WHERE order_status = 'Completed' GROUP BY customer_id
)
SELECT b.customer_id, recency_days, frequency, monetary,
       NTILE(5) OVER (ORDER BY recency_days DESC) AS r_score,
       CASE WHEN frequency >= 9 THEN 5 WHEN frequency >= 5 THEN 4 WHEN frequency >= 3 THEN 3
            WHEN frequency = 2 THEN 2 ELSE 1 END   AS f_score,
       NTILE(5) OVER (ORDER BY monetary)           AS m_score
FROM   rfm_base b
ORDER BY monetary DESC
LIMIT 15;

-- ---------------------------------------------------------------------
-- AQ06  CUSTOMER LIFETIME VALUE (CLV) ESTIMATION
-- WHAT   : A simple, explainable CLV model:
--             CLV = Average Order Value x Orders per customer per year
--                   x Expected customer lifetime (years)
--          and a profit version (x gross margin %).
-- WHY    : CTEs break the model into named, readable steps.
-- LOGIC  : Expected lifetime = 1 / annual churn rate, where annual churn =
--          share of 2024 buyers who did NOT buy again in 2025.
--          (Standard simplification used in e-commerce; it assumes churn
--          stays constant and ignores discounting.)
-- ASSUMPTION: observation window = 2 years (2024-2025).
-- OUTPUT : one row with every ingredient, so the result can be explained.
-- INTERVIEW: "What are the limits of this CLV formula?" Constant churn,
--            no discounting, averages hide very different customer types.
-- ---------------------------------------------------------------------
WITH totals AS (
    SELECT SUM(order_total) AS revenue, COUNT(*) AS orders, COUNT(DISTINCT customer_id) AS buyers
    FROM   vw_order_totals WHERE order_status = 'Completed'
),
margin AS (
    SELECT SUM(profit) / SUM(revenue) AS gross_margin FROM vw_sales_fact
),
churn AS (
    SELECT 1 - COUNT(DISTINCT c25.customer_id) / COUNT(DISTINCT c24.customer_id) AS annual_churn
    FROM  (SELECT DISTINCT customer_id FROM Orders WHERE order_status = 'Completed' AND YEAR(order_date) = 2024) c24
    LEFT JOIN (SELECT DISTINCT customer_id FROM Orders WHERE order_status = 'Completed' AND YEAR(order_date) = 2025) c25
           ON c25.customer_id = c24.customer_id
)
SELECT ROUND(t.revenue / t.orders, 2)                                  AS avg_order_value,
       ROUND(t.orders / t.buyers / 2, 2)                               AS orders_per_customer_per_year,
       ROUND(c.annual_churn * 100, 1)                                  AS annual_churn_pct,
       ROUND(1 / c.annual_churn, 2)                                    AS expected_lifetime_years,
       ROUND(t.revenue / t.orders * (t.orders / t.buyers / 2) / c.annual_churn, 0)                  AS clv_revenue,
       ROUND(t.revenue / t.orders * (t.orders / t.buyers / 2) / c.annual_churn * m.gross_margin, 0) AS clv_gross_profit
FROM   totals t CROSS JOIN churn c CROSS JOIN margin m;

-- Realised (historical) lifetime value: top 10 customers to date
SELECT v.customer_id, v.customer_name, v.city, v.completed_orders,
       v.lifetime_revenue, ROUND(SUM(f.profit), 2) AS lifetime_profit
FROM   vw_customer_360 v
JOIN   vw_sales_fact f ON f.customer_id = v.customer_id
GROUP BY v.customer_id, v.customer_name, v.city, v.completed_orders, v.lifetime_revenue
ORDER BY v.lifetime_revenue DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- AQ07  COHORT RETENTION ANALYSIS
-- WHAT   : Groups customers by the month of their FIRST purchase (cohort) and
--          shows what % of each cohort bought again 1, 2, 3 ... 6 months later.
-- WHY    : TIMESTAMPDIFF(MONTH, ...) turns two dates into "months since
--          first purchase"; conditional aggregation pivots the result into
--          columns (M0 = 100% by definition).
-- LOGIC  : A rising or falling retention curve across cohorts tells whether
--          the product / service / campaigns are getting better or worse.
-- CAVEAT : Customers who registered before 2024 may have bought before our
--          data starts, so the earliest cohorts (Jan-Mar 2024) contain
--          existing customers - interpret them carefully.
-- OUTPUT : one row per cohort month, columns M0..M6 in percent.
-- INTERVIEW: "Cohort vs segment?" A cohort is defined by WHEN something
--            happened (join/first-purchase date); a segment by WHAT they are.
-- ---------------------------------------------------------------------
WITH first_purchase AS (
    SELECT customer_id,
           CAST(DATE_FORMAT(MIN(order_date), '%Y-%m-01') AS DATE) AS cohort_month
    FROM   Orders WHERE order_status = 'Completed'
    GROUP BY customer_id
),
activity AS (
    SELECT DISTINCT customer_id, CAST(DATE_FORMAT(order_date, '%Y-%m-01') AS DATE) AS activity_month
    FROM   Orders WHERE order_status = 'Completed'
),
cohort_data AS (
    SELECT f.cohort_month,
           TIMESTAMPDIFF(MONTH, f.cohort_month, a.activity_month) AS month_number,
           COUNT(DISTINCT a.customer_id)                           AS active_customers
    FROM   first_purchase f
    JOIN   activity a ON a.customer_id = f.customer_id
    GROUP BY f.cohort_month, month_number
)
SELECT DATE_FORMAT(cohort_month, '%Y-%m') AS cohort,
       MAX(CASE WHEN month_number = 0 THEN active_customers END)                  AS cohort_size,
       ROUND(100 * MAX(CASE WHEN month_number = 1 THEN active_customers END) / MAX(CASE WHEN month_number = 0 THEN active_customers END), 1) AS M1,
       ROUND(100 * MAX(CASE WHEN month_number = 2 THEN active_customers END) / MAX(CASE WHEN month_number = 0 THEN active_customers END), 1) AS M2,
       ROUND(100 * MAX(CASE WHEN month_number = 3 THEN active_customers END) / MAX(CASE WHEN month_number = 0 THEN active_customers END), 1) AS M3,
       ROUND(100 * MAX(CASE WHEN month_number = 4 THEN active_customers END) / MAX(CASE WHEN month_number = 0 THEN active_customers END), 1) AS M4,
       ROUND(100 * MAX(CASE WHEN month_number = 5 THEN active_customers END) / MAX(CASE WHEN month_number = 0 THEN active_customers END), 1) AS M5,
       ROUND(100 * MAX(CASE WHEN month_number = 6 THEN active_customers END) / MAX(CASE WHEN month_number = 0 THEN active_customers END), 1) AS M6
FROM   cohort_data
GROUP BY cohort_month
ORDER BY cohort_month;

-- ---------------------------------------------------------------------
-- AQ08  CUSTOMER CHURN IDENTIFICATION
-- WHAT   : Flags customers whose silence is long compared with THEIR OWN
--          normal buying rhythm.
-- WHY    : LAG() gives the gap between consecutive orders; the average gap is
--          the customer's "normal rhythm".
-- LOGIC  : gap_ratio = days since last order / customer's average gap.
--          <= 1.5 Active | 1.5-3 At Risk | > 3 Churned.
--          One-time buyers have no rhythm, so we use a fixed 180-day rule.
--          This is better than one fixed cut-off for everyone: a champion
--          who buys every 20 days is "late" after 60 days, whereas an
--          occasional buyer who buys every 120 days is perfectly normal.
-- OUTPUT : (1) summary by status with revenue at risk  (2) 15 highest-value
--          at-risk / churned customers to win back.
-- INTERVIEW: "How would you define churn in a non-subscription business?"
--            By inactivity relative to expected purchase cycle.
-- ---------------------------------------------------------------------
WITH order_seq AS (
    SELECT customer_id, DATE(order_date) AS order_day,
           LAG(DATE(order_date)) OVER (PARTITION BY customer_id ORDER BY order_date) AS prev_day
    FROM   Orders WHERE order_status = 'Completed'
),
rhythm AS (
    SELECT customer_id, COUNT(*) AS orders, MAX(order_day) AS last_order_day,
           AVG(DATEDIFF(order_day, prev_day)) AS avg_gap_days
    FROM   order_seq GROUP BY customer_id
),
churn_status AS (
    SELECT r.*, DATEDIFF(@as_of, last_order_day) AS days_since_last,
           ROUND(DATEDIFF(@as_of, last_order_day) / NULLIF(avg_gap_days, 0), 2) AS gap_ratio,
           CASE WHEN orders = 1 AND DATEDIFF(@as_of, last_order_day) > 180 THEN 'Churned (one-time buyer)'
                WHEN orders = 1                                             THEN 'Single purchase - nurture'
                WHEN DATEDIFF(@as_of, last_order_day) / avg_gap_days > 3    THEN 'Churned'
                WHEN DATEDIFF(@as_of, last_order_day) / avg_gap_days > 1.5  THEN 'At Risk'
                ELSE 'Active' END AS status
    FROM   rhythm r
)
SELECT cs.status, COUNT(*) AS customers,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct,
       ROUND(SUM(c.lifetime_revenue), 0)                AS historic_revenue_of_group
FROM   churn_status cs
JOIN   vw_customer_360 c ON c.customer_id = cs.customer_id
GROUP BY cs.status
ORDER BY customers DESC;

WITH order_seq AS (
    SELECT customer_id, DATE(order_date) AS order_day,
           LAG(DATE(order_date)) OVER (PARTITION BY customer_id ORDER BY order_date) AS prev_day
    FROM   Orders WHERE order_status = 'Completed'
),
rhythm AS (
    SELECT customer_id, COUNT(*) AS orders, MAX(order_day) AS last_order_day, AVG(DATEDIFF(order_day, prev_day)) AS avg_gap_days
    FROM order_seq GROUP BY customer_id HAVING COUNT(*) >= 3
)
SELECT r.customer_id, c.customer_name, c.city, r.orders, ROUND(r.avg_gap_days, 0) AS usual_gap_days,
       DATEDIFF(@as_of, r.last_order_day) AS days_silent, c.lifetime_revenue
FROM   rhythm r JOIN vw_customer_360 c ON c.customer_id = r.customer_id
WHERE  DATEDIFF(@as_of, r.last_order_day) / r.avg_gap_days > 3
ORDER BY c.lifetime_revenue DESC
LIMIT 15;

-- ---------------------------------------------------------------------
-- AQ09  Days between purchases with LEAD (repeat-purchase interval)
-- WHAT   : For every order, the number of days until the same customer's next
--          order, then a histogram of those gaps.
-- WHY    : LEAD() looks at the NEXT row inside each customer (PARTITION BY).
-- LOGIC  : Tells marketing how long to wait before sending a "time to
--          re-order" reminder.
-- OUTPUT : gap buckets with counts.
-- ---------------------------------------------------------------------
WITH gaps AS (
    SELECT customer_id, DATE(order_date) AS d,
           DATEDIFF(LEAD(DATE(order_date)) OVER (PARTITION BY customer_id ORDER BY order_date), DATE(order_date)) AS days_to_next
    FROM   Orders WHERE order_status = 'Completed'
)
SELECT CASE WHEN days_to_next <= 14 THEN '1. within 2 weeks'
            WHEN days_to_next <= 30 THEN '2. 15-30 days'
            WHEN days_to_next <= 60 THEN '3. 31-60 days'
            WHEN days_to_next <= 120 THEN '4. 61-120 days'
            ELSE '5. more than 120 days' END AS time_to_repurchase,
       COUNT(*) AS repeat_orders,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct
FROM   gaps
WHERE  days_to_next IS NOT NULL
GROUP BY time_to_repurchase
ORDER BY time_to_repurchase;

-- ---------------------------------------------------------------------
-- AQ10  ROW_NUMBER : the first product category each customer ever bought
-- WHAT   : Picks every customer's first order line and counts which category
--          customers "enter" through.
-- WHY    : ROW_NUMBER() OVER (PARTITION BY customer ORDER BY date) numbers
--          each customer's lines; rn = 1 is the earliest.
-- OUTPUT : 6 rows (category, customers, share).
-- VALUE  : Which department is the best "door opener" for new customers?
-- INTERVIEW: "How do you get the first/latest row per group?" ROW_NUMBER()
--            in a CTE, then filter rn = 1.
-- ---------------------------------------------------------------------
WITH numbered AS (
    SELECT customer_id, category,
           ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY order_date, order_detail_id) AS rn
    FROM   vw_sales_fact
)
SELECT category AS first_purchase_category, COUNT(*) AS customers,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct
FROM   numbered WHERE rn = 1
GROUP BY category
ORDER BY customers DESC;

-- ---------------------------------------------------------------------
-- AQ11  NTILE : how concentrated is revenue? (customer deciles)
-- WHAT   : Splits buying customers into 10 equal groups by spend and shows
--          each group's share of total revenue.
-- LOGIC  : If the top decile brings most revenue, losing a few customers
--          hurts a lot (concentration risk).
-- OUTPUT : 10 rows.
-- ---------------------------------------------------------------------
WITH spend AS (
    SELECT customer_id, SUM(order_total) AS total FROM vw_order_totals WHERE order_status = 'Completed' GROUP BY customer_id
),
deciles AS (SELECT customer_id, total, NTILE(10) OVER (ORDER BY total DESC) AS decile FROM spend)
SELECT decile, COUNT(*) AS customers, ROUND(SUM(total), 0) AS revenue,
       ROUND(100 * SUM(total) / SUM(SUM(total)) OVER (), 1) AS pct_of_revenue,
       ROUND(100 * SUM(SUM(total)) OVER (ORDER BY decile) / SUM(SUM(total)) OVER (), 1) AS cumulative_pct
FROM   deciles GROUP BY decile ORDER BY decile;

-- =====================================================================
-- PART C - PRODUCT ANALYTICS
-- =====================================================================

-- ---------------------------------------------------------------------
-- AQ12  RANK vs DENSE_RANK vs ROW_NUMBER : top 3 products per category
-- WHAT   : Ranks products by revenue inside each category and keeps top 3.
-- WHY    : PARTITION BY restarts the ranking for each category.
--          ROW_NUMBER = always unique (1,2,3,4)
--          RANK       = ties share a number and leave a gap (1,2,2,4)
--          DENSE_RANK = ties share a number, no gap          (1,2,2,3)
-- OUTPUT : 18 rows (6 categories x 3).
-- INTERVIEW: "Difference between RANK and DENSE_RANK?" See above.
-- ---------------------------------------------------------------------
WITH product_rev AS (
    SELECT category, product_id, product_name, ROUND(SUM(revenue), 0) AS revenue, SUM(quantity) AS units
    FROM   vw_sales_fact GROUP BY category, product_id, product_name
),
ranked AS (
    SELECT *,
           ROW_NUMBER() OVER (PARTITION BY category ORDER BY revenue DESC) AS row_num,
           RANK()       OVER (PARTITION BY category ORDER BY revenue DESC) AS rnk,
           DENSE_RANK() OVER (PARTITION BY category ORDER BY revenue DESC) AS dense_rnk
    FROM   product_rev
)
SELECT category, product_name, units, revenue, row_num, rnk, dense_rnk
FROM   ranked WHERE row_num <= 3
ORDER BY category, row_num;

-- ---------------------------------------------------------------------
-- AQ13  ABC / Pareto analysis of the product range
-- WHAT   : Ranks every product by revenue and calculates cumulative share.
--          A = products making the first 80% of revenue,
--          B = next 15%, C = last 5%.
-- WHY    : SUM() OVER (ORDER BY ...) builds the cumulative percentage.
-- LOGIC  : A-products deserve never-out-of-stock priority; C-products are
--          candidates for range reduction.
-- OUTPUT : class summary (how many products form each class).
-- ---------------------------------------------------------------------
WITH rev AS (
    SELECT product_id, SUM(revenue) AS revenue FROM vw_sales_fact GROUP BY product_id
),
cum AS (
    SELECT product_id, revenue,
           100 * SUM(revenue) OVER (ORDER BY revenue DESC, product_id) / SUM(revenue) OVER () AS cum_pct
    FROM   rev
)
SELECT CASE WHEN cum_pct <= 80 THEN 'A (top 80% of revenue)'
            WHEN cum_pct <= 95 THEN 'B (next 15%)' ELSE 'C (last 5%)' END AS abc_class,
       COUNT(*) AS products, ROUND(SUM(revenue), 0) AS revenue
FROM   cum GROUP BY abc_class ORDER BY abc_class;

-- ---------------------------------------------------------------------
-- AQ14  Product growth: units sold 2025 vs 2024 (pivot with CASE)
-- WHAT   : For each product, units in 2024, units in 2025 and % change.
-- WHY    : Conditional aggregation (SUM(CASE ...)) pivots years into columns.
-- OUTPUT : 5 fastest growing and 5 fastest shrinking products (min. 20 units in 2024).
-- ---------------------------------------------------------------------
WITH y AS (
    SELECT product_name,
           SUM(CASE WHEN order_year = 2024 THEN quantity ELSE 0 END) AS units_2024,
           SUM(CASE WHEN order_year = 2025 THEN quantity ELSE 0 END) AS units_2025
    FROM   vw_sales_fact GROUP BY product_name HAVING units_2024 >= 20
)
(SELECT 'Growing' AS trend, product_name, units_2024, units_2025,
        ROUND(100 * (units_2025 - units_2024) / units_2024, 1) AS change_pct FROM y ORDER BY change_pct DESC LIMIT 5)
UNION ALL
(SELECT 'Shrinking', product_name, units_2024, units_2025,
        ROUND(100 * (units_2025 - units_2024) / units_2024, 1) AS change_pct FROM y ORDER BY change_pct ASC LIMIT 5);

-- =====================================================================
-- PART D - INVENTORY RISK
-- =====================================================================

-- ---------------------------------------------------------------------
-- AQ15  INVENTORY RISK ANALYSIS
-- WHAT   : Classifies every store-product stock line (vw_inventory_status)
--          as Out of Stock / Below Reorder / Healthy / Overstock / Dead Stock
--          and totals the cash tied up.
-- LOGIC  : Stock-outs = lost sales; overstock and dead stock = cash locked
--          in shelves.  Both are risks, in opposite directions.
-- OUTPUT : (1) status summary  (2) stores with the most capital tied up in
--          dead + overstock  (3) 10 fast-moving items about to run out.
-- ---------------------------------------------------------------------
SELECT stock_status, COUNT(*) AS stock_lines, SUM(quantity_on_hand) AS units,
       ROUND(SUM(stock_value_at_cost), 0) AS stock_value_at_cost,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_of_lines
FROM   vw_inventory_status
GROUP BY stock_status
ORDER BY stock_value_at_cost DESC;

SELECT store_name,
       SUM(CASE WHEN stock_status IN ('Dead Stock', 'Overstock') THEN stock_value_at_cost ELSE 0 END)  AS capital_tied_up,
       SUM(CASE WHEN stock_status IN ('Out of Stock', 'Below Reorder Level') THEN 1 ELSE 0 END)         AS lines_at_stockout_risk,
       COUNT(*)                                                                                          AS stock_lines
FROM   vw_inventory_status
GROUP BY store_name
ORDER BY capital_tied_up DESC;

SELECT store_name, product_name, quantity_on_hand, reorder_level, units_per_day, days_of_cover
FROM   vw_inventory_status
WHERE  stock_status IN ('Out of Stock', 'Below Reorder Level') AND units_per_day > 0
ORDER BY units_per_day DESC, days_of_cover
LIMIT 10;

-- =====================================================================
-- PART E - RECURSIVE CTEs
-- =====================================================================

-- ---------------------------------------------------------------------
-- AQ16  RECURSIVE CTE #1 : full employee reporting chain
-- WHAT   : Walks the org chart from the Director down to every sales
--          associate, with level and the full reporting path.
-- WHY    : A recursive CTE has an ANCHOR (the top boss) and a RECURSIVE
--          part that repeatedly joins children to the rows found so far.
-- OUTPUT : 77 rows; level 1 = Director ... level 4 = associates.
-- INTERVIEW: "How do you query a hierarchy of unknown depth?" Recursive CTE.
-- ---------------------------------------------------------------------
WITH RECURSIVE org AS (
    SELECT employee_id, CONCAT(first_name, ' ', last_name) AS employee, job_title, manager_id,
           1 AS level, CAST(CONCAT(first_name, ' ', last_name) AS CHAR(500)) AS reporting_path
    FROM   Employees WHERE manager_id IS NULL
    UNION ALL
    SELECT e.employee_id, CONCAT(e.first_name, ' ', e.last_name), e.job_title, e.manager_id,
           o.level + 1, CONCAT(o.reporting_path, ' > ', e.first_name, ' ', e.last_name)
    FROM   Employees e
    JOIN   org o ON e.manager_id = o.employee_id
)
SELECT level, COUNT(*) AS employees, MIN(job_title) AS example_title FROM org GROUP BY level ORDER BY level;

WITH RECURSIVE org AS (
    SELECT employee_id, CONCAT(first_name, ' ', last_name) AS employee, job_title, manager_id, 1 AS level,
           CAST(CONCAT(first_name, ' ', last_name) AS CHAR(500)) AS reporting_path
    FROM   Employees WHERE manager_id IS NULL
    UNION ALL
    SELECT e.employee_id, CONCAT(e.first_name, ' ', e.last_name), e.job_title, e.manager_id, o.level + 1,
           CONCAT(o.reporting_path, ' > ', e.first_name, ' ', e.last_name)
    FROM   Employees e JOIN org o ON e.manager_id = o.employee_id
)
SELECT employee, job_title, level, reporting_path FROM org WHERE level = 4 ORDER BY reporting_path LIMIT 5;

-- ---------------------------------------------------------------------
-- AQ17  RECURSIVE CTE #2 : category tree with full path
-- WHAT   : Builds "Electronics > Laptops" style paths from the parent-child
--          Categories table.
-- OUTPUT : 30 rows (6 parents + 24 sub-categories).
-- ---------------------------------------------------------------------
WITH RECURSIVE cat_tree AS (
    SELECT category_id, category_name, parent_category_id, 1 AS depth,
           CAST(category_name AS CHAR(200)) AS full_path
    FROM   Categories WHERE parent_category_id IS NULL
    UNION ALL
    SELECT c.category_id, c.category_name, c.parent_category_id, t.depth + 1,
           CONCAT(t.full_path, ' > ', c.category_name)
    FROM   Categories c JOIN cat_tree t ON c.parent_category_id = t.category_id
)
SELECT depth, full_path FROM cat_tree ORDER BY full_path LIMIT 12;

-- ---------------------------------------------------------------------
-- AQ18  RECURSIVE CTE #3 : calendar generator (fills months with no sales)
-- WHAT   : Generates all 24 months, then LEFT JOINs monthly revenue of one
--          category so a month with zero sales still shows up as 0.
-- WHY    : GROUP BY alone silently drops months that have no rows, which
--          would hide gaps in a chart.
-- OUTPUT : 24 rows; revenue 0 where Furniture had no completed sales.
-- ---------------------------------------------------------------------
WITH RECURSIVE months AS (
    SELECT DATE('2024-01-01') AS month_start
    UNION ALL
    SELECT DATE_ADD(month_start, INTERVAL 1 MONTH) FROM months WHERE month_start < '2025-12-01'
),
furniture AS (
    SELECT order_month, SUM(revenue) AS revenue FROM vw_sales_fact WHERE sub_category = 'Furniture' GROUP BY order_month
)
SELECT DATE_FORMAT(m.month_start, '%Y-%m') AS month, COALESCE(ROUND(f.revenue, 0), 0) AS furniture_revenue
FROM   months m LEFT JOIN furniture f ON f.order_month = DATE_FORMAT(m.month_start, '%Y-%m')
ORDER BY m.month_start;
