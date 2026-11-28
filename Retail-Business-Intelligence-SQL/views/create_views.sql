-- =====================================================================
-- views/create_views.sql
-- Reusable reporting layer. Run AFTER insert_data.sql.
--
-- BUSINESS DEFINITIONS used everywhere in this project
--   Revenue (a.k.a. gross sales) = SUM(line_total) of orders whose
--                                  order_status = 'Completed'
--   Net revenue                  = Revenue - Approved refunds
--   Profit (gross margin)        = line_total - quantity * cost_price
--   "As-of date"                 = latest order date in the data
--                                  (so results stay reproducible; we never
--                                   use CURDATE(), which would drift)
-- Why views?  They hide complex joins, give analysts one consistent
-- definition of "revenue", and add a security layer.
-- =====================================================================
USE retail_bi;

-- ---------------------------------------------------------------------
-- 1) vw_order_totals : one row per order with its computed value
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_order_totals AS
SELECT  o.order_id,
        o.customer_id,
        o.store_id,
        o.employee_id,
        o.order_date,
        o.order_status,
        o.sales_channel,
        COUNT(d.order_detail_id)  AS line_items,
        SUM(d.quantity)           AS units,
        SUM(d.line_total)         AS order_total
FROM    Orders o
JOIN    Order_Details d ON d.order_id = o.order_id
GROUP BY o.order_id, o.customer_id, o.store_id, o.employee_id,
         o.order_date, o.order_status, o.sales_channel;

-- ---------------------------------------------------------------------
-- 2) vw_sales_fact : the "fact table" - one row per COMPLETED order line
--    with all dimensions attached. Most BI queries start here.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_sales_fact AS
SELECT  d.order_detail_id,
        o.order_id,
        o.order_date,
        DATE(o.order_date)                     AS order_day,
        DATE_FORMAT(o.order_date, '%Y-%m')     AS order_month,
        YEAR(o.order_date)                     AS order_year,
        o.sales_channel,
        o.customer_id,
        o.store_id,
        s.store_name,
        s.city                                 AS store_city,
        s.region,
        p.product_id,
        p.product_name,
        p.brand,
        sc.category_name                       AS sub_category,
        pc.category_name                       AS category,
        d.quantity,
        d.unit_price,
        d.discount_pct,
        d.line_total                           AS revenue,
        d.quantity * p.cost_price              AS cogs,
        d.line_total - d.quantity * p.cost_price AS profit
FROM    Order_Details d
JOIN    Orders      o  ON o.order_id    = d.order_id
JOIN    Products    p  ON p.product_id  = d.product_id
JOIN    Categories  sc ON sc.category_id = p.category_id
JOIN    Categories  pc ON pc.category_id = sc.parent_category_id
JOIN    Stores      s  ON s.store_id    = o.store_id
WHERE   o.order_status = 'Completed';

-- ---------------------------------------------------------------------
-- 3) vw_customer_360 : one row per customer (lifetime behaviour)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_customer_360 AS
SELECT  c.customer_id,
        CONCAT(c.first_name, ' ', c.last_name)            AS customer_name,
        c.city,
        c.state,
        c.registration_date,
        c.acquisition_channel,
        COUNT(t.order_id)                                 AS completed_orders,
        COALESCE(SUM(t.order_total), 0)                   AS lifetime_revenue,
        ROUND(AVG(t.order_total), 2)                      AS avg_order_value,
        MIN(DATE(t.order_date))                           AS first_order_date,
        MAX(DATE(t.order_date))                           AS last_order_date,
        DATEDIFF((SELECT DATE(MAX(order_date)) FROM Orders),
                 MAX(DATE(t.order_date)))                 AS days_since_last_order
FROM    Customers c
LEFT JOIN vw_order_totals t
       ON t.customer_id = c.customer_id AND t.order_status = 'Completed'
GROUP BY c.customer_id, c.first_name, c.last_name, c.city, c.state,
         c.registration_date, c.acquisition_channel;

-- ---------------------------------------------------------------------
-- 4) vw_product_performance : sales, profit and return rate per product
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_product_performance AS
SELECT  p.product_id,
        p.product_name,
        pc.category_name                                   AS category,
        sc.category_name                                   AS sub_category,
        p.is_active,
        COALESCE(SUM(f.quantity), 0)                       AS units_sold,
        COALESCE(SUM(f.revenue), 0)                        AS revenue,
        COALESCE(SUM(f.profit), 0)                         AS profit,
        COALESCE(r.units_returned, 0)                      AS units_returned,
        ROUND(100 * COALESCE(r.units_returned, 0) / NULLIF(SUM(f.quantity), 0), 2) AS return_rate_pct
FROM    Products p
JOIN    Categories sc ON sc.category_id = p.category_id
JOIN    Categories pc ON pc.category_id = sc.parent_category_id
LEFT JOIN vw_sales_fact f ON f.product_id = p.product_id
LEFT JOIN (SELECT d.product_id, SUM(r.quantity_returned) AS units_returned
           FROM   Returns r
           JOIN   Order_Details d ON d.order_detail_id = r.order_detail_id
           WHERE  r.return_status = 'Approved'
           GROUP BY d.product_id) r ON r.product_id = p.product_id
GROUP BY p.product_id, p.product_name, pc.category_name, sc.category_name,
         p.is_active, r.units_returned;

-- ---------------------------------------------------------------------
-- 5) vw_inventory_status : stock health per store x product
--    velocity = units sold in the last 180 days / 180
--    days_of_cover = on-hand / velocity
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_inventory_status AS
WITH as_of AS (SELECT DATE(MAX(order_date)) AS d FROM Orders),
velocity AS (
    SELECT o.store_id, d.product_id, SUM(d.quantity) / 180 AS units_per_day
    FROM   Orders o
    JOIN   Order_Details d ON d.order_id = o.order_id
    CROSS JOIN as_of
    WHERE  o.order_status <> 'Cancelled'
      AND  DATE(o.order_date) > DATE_SUB(as_of.d, INTERVAL 180 DAY)
    GROUP BY o.store_id, d.product_id
)
SELECT  i.store_id,
        s.store_name,
        i.product_id,
        p.product_name,
        i.quantity_on_hand,
        i.reorder_level,
        i.max_stock_level,
        i.last_restock_date,
        ROUND(COALESCE(v.units_per_day, 0), 3)                         AS units_per_day,
        ROUND(i.quantity_on_hand / NULLIF(v.units_per_day, 0), 1)      AS days_of_cover,
        ROUND(i.quantity_on_hand * p.cost_price, 2)                    AS stock_value_at_cost,
        CASE
            WHEN i.quantity_on_hand = 0                         THEN 'Out of Stock'
            WHEN v.units_per_day IS NULL                        THEN 'Dead Stock'          -- no sale in 180 days
            WHEN i.quantity_on_hand <= i.reorder_level          THEN 'Below Reorder Level'
            WHEN i.quantity_on_hand > i.max_stock_level         THEN 'Overstock'
            ELSE 'Healthy'
        END                                                             AS stock_status
FROM    Inventory i
JOIN    Stores   s ON s.store_id   = i.store_id
JOIN    Products p ON p.product_id = i.product_id
LEFT JOIN velocity v ON v.store_id = i.store_id AND v.product_id = i.product_id;

-- ---------------------------------------------------------------------
-- 6) vw_monthly_revenue : monthly KPI table (gross, refunds, net, AOV)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_monthly_revenue AS
SELECT  m.order_month,
        m.orders,
        m.customers,
        m.revenue,
        COALESCE(rf.refunds, 0)                         AS refunds,
        m.revenue - COALESCE(rf.refunds, 0)             AS net_revenue,
        ROUND(m.revenue / m.orders, 2)                  AS avg_order_value
FROM (SELECT DATE_FORMAT(order_date, '%Y-%m') AS order_month,
             COUNT(*)                          AS orders,
             COUNT(DISTINCT customer_id)       AS customers,
             SUM(order_total)                  AS revenue
      FROM   vw_order_totals
      WHERE  order_status = 'Completed'
      GROUP BY DATE_FORMAT(order_date, '%Y-%m')) m
LEFT JOIN (SELECT DATE_FORMAT(return_date, '%Y-%m') AS order_month,
                  SUM(refund_amount)               AS refunds
           FROM   Returns
           WHERE  return_status = 'Approved'
           GROUP BY DATE_FORMAT(return_date, '%Y-%m')) rf
       ON rf.order_month = m.order_month;

-- Quick smoke test of every view
SELECT 'vw_order_totals' AS view_name, COUNT(*) AS row_count FROM vw_order_totals
UNION ALL SELECT 'vw_sales_fact', COUNT(*) FROM vw_sales_fact
UNION ALL SELECT 'vw_customer_360', COUNT(*) FROM vw_customer_360
UNION ALL SELECT 'vw_product_performance', COUNT(*) FROM vw_product_performance
UNION ALL SELECT 'vw_inventory_status', COUNT(*) FROM vw_inventory_status
UNION ALL SELECT 'vw_monthly_revenue', COUNT(*) FROM vw_monthly_revenue;
