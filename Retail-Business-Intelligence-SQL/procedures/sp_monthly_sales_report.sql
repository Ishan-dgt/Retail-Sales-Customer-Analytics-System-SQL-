-- =====================================================================
-- procedures/sp_monthly_sales_report.sql
-- Monthly sales report for a year, optionally filtered to one store.
-- Concepts: optional parameter pattern (NULL = all), input validation,
--           window function (running total) inside a procedure.
-- Usage: CALL sp_monthly_sales_report(2025, NULL);   -- all stores
--        CALL sp_monthly_sales_report(2025, 2);      -- store 2 only
-- =====================================================================
USE retail_bi;
DELIMITER $$
DROP PROCEDURE IF EXISTS sp_monthly_sales_report$$
CREATE PROCEDURE sp_monthly_sales_report(IN p_year INT, IN p_store_id INT UNSIGNED)
BEGIN
    IF p_year NOT BETWEEN 2000 AND 2100 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid year';
    END IF;
    IF p_store_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM Stores WHERE store_id = p_store_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unknown store';
    END IF;

    SELECT order_month,
           COUNT(DISTINCT order_id)                                   AS orders,
           ROUND(SUM(revenue), 2)                                     AS revenue,
           ROUND(SUM(profit), 2)                                      AS profit,
           ROUND(100 * SUM(profit) / SUM(revenue), 1)                 AS margin_pct,
           ROUND(SUM(SUM(revenue)) OVER (ORDER BY order_month), 2)    AS running_total
    FROM   vw_sales_fact
    WHERE  order_year = p_year
      AND  (p_store_id IS NULL OR store_id = p_store_id)
    GROUP BY order_month
    ORDER BY order_month;
END$$
DELIMITER ;
