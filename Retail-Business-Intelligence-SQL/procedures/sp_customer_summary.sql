-- =====================================================================
-- procedures/sp_customer_summary.sql
-- One call returns a 360-degree report for a customer (3 result sets):
--   1) profile + lifetime metrics  2) last 5 orders  3) top categories
-- Concepts: parameterised report, multiple result sets, views reuse.
-- Usage: CALL sp_customer_summary(1082);
-- =====================================================================
USE retail_bi;
DELIMITER $$
DROP PROCEDURE IF EXISTS sp_customer_summary$$
CREATE PROCEDURE sp_customer_summary(IN p_customer_id INT UNSIGNED)
BEGIN
    IF NOT EXISTS (SELECT 1 FROM Customers WHERE customer_id = p_customer_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer not found';
    END IF;

    SELECT customer_id, customer_name, city, registration_date, acquisition_channel,
           completed_orders, lifetime_revenue, avg_order_value, first_order_date,
           last_order_date, days_since_last_order
    FROM   vw_customer_360 WHERE customer_id = p_customer_id;

    SELECT order_id, order_date, sales_channel, order_status, line_items, order_total
    FROM   vw_order_totals WHERE customer_id = p_customer_id
    ORDER BY order_date DESC LIMIT 5;

    SELECT category, SUM(quantity) AS units, ROUND(SUM(revenue), 2) AS revenue
    FROM   vw_sales_fact WHERE customer_id = p_customer_id
    GROUP BY category ORDER BY revenue DESC LIMIT 3;
END$$
DELIMITER ;
