-- =====================================================================
-- procedures/sp_process_return.sql
-- Registers a customer return for one order line.
-- Concepts: transaction, EXIT HANDLER, refund calculation, validation
--           delegated to trigger trg_validate_return (single source of truth).
-- Business rules
--   * refund = returned qty x price paid per unit (after discount)
--   * return window = 30 days from order date (checked here)
--   * quantity / status rules live in the trigger
-- Usage:  CALL sp_process_return(123, 1, 'Defective Product', @rid, @msg);
--         SELECT @rid, @msg;
-- =====================================================================
USE retail_bi;
DELIMITER $$
DROP PROCEDURE IF EXISTS sp_process_return$$
CREATE PROCEDURE sp_process_return(
    IN  p_order_detail_id INT UNSIGNED,
    IN  p_quantity        SMALLINT UNSIGNED,
    IN  p_reason          VARCHAR(30),
    OUT p_return_id       INT UNSIGNED,
    OUT p_message         VARCHAR(255)
)
BEGIN
    DECLARE v_unit_price DECIMAL(10,2);
    DECLARE v_discount   DECIMAL(5,2);
    DECLARE v_order_date DATE;
    DECLARE v_refund     DECIMAL(10,2);
    DECLARE v_err        TEXT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
        ROLLBACK;
        SET p_return_id = NULL;
        SET p_message   = CONCAT('FAILED (rolled back): ', v_err);
    END;

    SET p_return_id = NULL;
    START TRANSACTION;

    SELECT d.unit_price, d.discount_pct, DATE(o.order_date)
      INTO v_unit_price, v_discount, v_order_date
      FROM Order_Details d JOIN Orders o ON o.order_id = d.order_id
     WHERE d.order_detail_id = p_order_detail_id;

    IF v_unit_price IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order line not found';
    END IF;
    IF DATEDIFF(CURDATE(), v_order_date) > 30 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Return window of 30 days has expired';
    END IF;

    SET v_refund = ROUND(p_quantity * v_unit_price * (1 - v_discount / 100), 2);

    INSERT INTO Returns (order_detail_id, return_date, quantity_returned, return_reason, refund_amount, return_status)
    VALUES (p_order_detail_id, CURDATE(), p_quantity, p_reason, v_refund, 'Pending');
    SET p_return_id = LAST_INSERT_ID();

    COMMIT;
    SET p_message = CONCAT('SUCCESS: return ', p_return_id, ' registered, refund INR ', v_refund, ' (pending approval)');
END$$
DELIMITER ;
