-- =====================================================================
-- procedures/sp_place_order.sql
-- Places a complete order (header + lines + payment) as ONE atomic unit.
--
-- Concepts: stored procedure with IN/OUT parameters, JSON_TABLE (MySQL 8),
--           transactions (START TRANSACTION / COMMIT / ROLLBACK),
--           error handling (DECLARE EXIT HANDLER, SIGNAL, GET DIAGNOSTICS)
--
-- Business logic
--   1. Validate customer, store, employee, channel and payment method.
--   2. Check stock for every requested item (clear error message).
--   3. Insert the order, its lines (price = CURRENT list price) and payment.
--   4. Stock is reduced by trigger trg_reduce_stock_after_sale.
--   5. If ANYTHING fails, ROLLBACK - no half-created orders - and return a
--      readable message in p_message.
-- Usage
--   CALL sp_place_order(5, 2, 20, 'Online', 'UPI',
--        '[{"product_id": 1, "qty": 1, "discount": 5}, {"product_id": 70, "qty": 2}]',
--        @order_id, @msg);
--   SELECT @order_id, @msg;
-- Interview: "Why a transaction here?"  An order without lines or payment
--            is corrupt data.  ACID = all steps succeed or none do.
-- =====================================================================
USE retail_bi;
DELIMITER $$
DROP PROCEDURE IF EXISTS sp_place_order$$
CREATE PROCEDURE sp_place_order(
    IN  p_customer_id    INT UNSIGNED,
    IN  p_store_id       INT UNSIGNED,
    IN  p_employee_id    INT UNSIGNED,
    IN  p_channel        VARCHAR(10),
    IN  p_payment_method VARCHAR(15),
    IN  p_items          JSON,
    OUT p_order_id       INT UNSIGNED,
    OUT p_message        VARCHAR(255)
)
BEGIN
    DECLARE v_total DECIMAL(12,2);
    DECLARE v_bad   INT DEFAULT 0;
    DECLARE v_err   TEXT;

    -- Any SQL error: undo everything and report instead of crashing
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
        ROLLBACK;
        SET p_order_id = NULL;
        SET p_message  = CONCAT('FAILED (rolled back): ', v_err);
    END;

    SET p_order_id = NULL;
    START TRANSACTION;

    IF NOT EXISTS (SELECT 1 FROM Customers WHERE customer_id = p_customer_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unknown customer';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM Employees WHERE employee_id = p_employee_id AND store_id = p_store_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Employee does not work in this store';
    END IF;
    IF JSON_LENGTH(p_items) IS NULL OR JSON_LENGTH(p_items) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order has no items';
    END IF;

    -- Stock check: item must exist in the store inventory with enough units
    SELECT COUNT(*) INTO v_bad
    FROM   JSON_TABLE(p_items, '$[*]' COLUMNS (product_id INT UNSIGNED PATH '$.product_id',
                                               qty        INT          PATH '$.qty')) j
    LEFT JOIN Inventory i ON i.store_id = p_store_id AND i.product_id = j.product_id
    WHERE  i.inventory_id IS NULL OR i.quantity_on_hand < j.qty OR j.qty <= 0;
    IF v_bad > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Insufficient stock (or item not stocked) for at least one product';
    END IF;

    INSERT INTO Orders (customer_id, store_id, employee_id, order_date, order_status, sales_channel)
    VALUES (p_customer_id, p_store_id, p_employee_id, NOW(), 'Completed', p_channel);
    SET p_order_id = LAST_INSERT_ID();

    INSERT INTO Order_Details (order_id, product_id, quantity, unit_price, discount_pct)
    SELECT p_order_id, j.product_id, j.qty, p.unit_price, j.discount
    FROM   JSON_TABLE(p_items, '$[*]' COLUMNS (product_id INT UNSIGNED PATH '$.product_id',
                                               qty        INT          PATH '$.qty',
                                               discount   DECIMAL(5,2) PATH '$.discount' DEFAULT '0' ON EMPTY)) j
    JOIN   Products p ON p.product_id = j.product_id;

    SELECT SUM(line_total) INTO v_total FROM Order_Details WHERE order_id = p_order_id;

    INSERT INTO Payments (order_id, payment_date, payment_method, amount, payment_status)
    VALUES (p_order_id, NOW(), p_payment_method, v_total, 'Completed');

    COMMIT;
    SET p_message = CONCAT('SUCCESS: order ', p_order_id, ' created, total INR ', v_total);
END$$
DELIMITER ;
