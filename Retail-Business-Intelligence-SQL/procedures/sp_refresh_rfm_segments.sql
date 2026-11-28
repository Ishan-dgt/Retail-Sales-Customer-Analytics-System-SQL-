-- =====================================================================
-- procedures/sp_refresh_rfm_segments.sql
-- Materialises the RFM segmentation into a table (Customer_Segments) so BI
-- tools (Power BI / Tableau) can read it quickly. Schedule it nightly.
-- Concepts: CTEs inside INSERT...SELECT, NTILE, transaction + handler,
--           "refresh" pattern (delete + insert inside one transaction).
-- Business logic: identical to AQ05 in queries/advanced_queries.sql.
-- Usage: CALL sp_refresh_rfm_segments();  SELECT * FROM Customer_Segments LIMIT 10;
-- =====================================================================
USE retail_bi;

CREATE TABLE IF NOT EXISTS Customer_Segments (
    customer_id  INT UNSIGNED  NOT NULL,
    recency_days INT           NOT NULL,
    frequency    INT           NOT NULL,
    monetary     DECIMAL(12,2) NOT NULL,
    r_score      TINYINT       NOT NULL,
    f_score      TINYINT       NOT NULL,
    m_score      TINYINT       NOT NULL,
    segment      VARCHAR(30)   NOT NULL,
    refreshed_at DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (customer_id),
    CONSTRAINT fk_segment_customer FOREIGN KEY (customer_id) REFERENCES Customers (customer_id)
) ENGINE = InnoDB;

DELIMITER $$
DROP PROCEDURE IF EXISTS sp_refresh_rfm_segments$$
CREATE PROCEDURE sp_refresh_rfm_segments()
BEGIN
    DECLARE v_asof DATE;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;                       -- re-raise the original error to the caller
    END;

    SELECT DATE(MAX(order_date)) INTO v_asof FROM Orders;

    START TRANSACTION;
    DELETE FROM Customer_Segments;

    INSERT INTO Customer_Segments (customer_id, recency_days, frequency, monetary, r_score, f_score, m_score, segment)
    WITH base AS (
        SELECT customer_id, DATEDIFF(v_asof, MAX(DATE(order_date))) AS recency_days,
               COUNT(*) AS frequency, SUM(order_total) AS monetary
        FROM   vw_order_totals WHERE order_status = 'Completed' GROUP BY customer_id
    ),
    scored AS (
        SELECT *, NTILE(5) OVER (ORDER BY recency_days DESC) AS r_score,
               CASE WHEN frequency >= 9 THEN 5 WHEN frequency >= 5 THEN 4 WHEN frequency >= 3 THEN 3
                    WHEN frequency = 2 THEN 2 ELSE 1 END AS f_score,
               NTILE(5) OVER (ORDER BY monetary) AS m_score
        FROM base
    )
    SELECT customer_id, recency_days, frequency, monetary, r_score, f_score, m_score,
           CASE WHEN r_score >= 4 AND f_score >= 4 AND m_score >= 4 THEN 'Champions'
                WHEN r_score <= 2 AND f_score >= 4                   THEN 'Cant Lose Them'
                WHEN f_score >= 4 AND r_score >= 3                   THEN 'Loyal Customers'
                WHEN r_score <= 2 AND f_score >= 3                   THEN 'At Risk'
                WHEN r_score >= 4 AND f_score = 1                    THEN 'New Customers'
                WHEN r_score >= 4 AND f_score BETWEEN 2 AND 3        THEN 'Potential Loyalists'
                WHEN r_score <= 2 AND f_score <= 2                   THEN 'Hibernating'
                ELSE 'Need Attention' END
    FROM scored;

    COMMIT;
    SELECT segment, COUNT(*) AS customers, ROUND(AVG(monetary), 0) AS avg_spend
    FROM   Customer_Segments GROUP BY segment ORDER BY customers DESC;
END$$
DELIMITER ;
