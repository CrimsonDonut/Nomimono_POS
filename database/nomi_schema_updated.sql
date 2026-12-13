-- =====================================================================
-- NOMI : PostgreSQL schema + programmability + security  (staff-only POS)
-- Follows the group's SAD paper: 14 tables + audit_logs (added for the DBA rubric).
-- Rubric map:
--   1 generate_series  -> nomi_seed.sql
--   2 indexes          -> section 2
--   3 functions        -> section 5
--   4 procedures       -> section 6
--   5 roles/GRANT      -> section 7
--   6 triggers         -> section 4
--   7 HA               -> nomi_ha_guide.md
-- Run as a superuser (e.g. postgres) on an empty database.
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;   -- password hashing (crypt / gen_salt)

-- New functions/procedures are NOT executable by PUBLIC by default
ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON ROUTINES FROM PUBLIC;

-- =====================================================================
-- 1. TABLES
-- =====================================================================
CREATE TABLE users (
    user_id        SERIAL PRIMARY KEY,
    full_name      VARCHAR(100) NOT NULL,
    username       VARCHAR(50)  NOT NULL UNIQUE,
    password_hash  TEXT NOT NULL,
    role           VARCHAR(10)  NOT NULL CHECK (role IN ('owner','cashier','kitchen')),
    is_active      BOOLEAN NOT NULL DEFAULT TRUE            -- added: deactivate instead of delete
);

CREATE TABLE categories (
    category_id    SERIAL PRIMARY KEY,
    category_name  VARCHAR(50) NOT NULL UNIQUE
);

CREATE TABLE menu_items (
    item_id        SERIAL PRIMARY KEY,
    category_id    INT NOT NULL REFERENCES categories(category_id),
    item_name      VARCHAR(100) NOT NULL,
    price          NUMERIC(10,2) NOT NULL CHECK (price >= 0),
    is_available   BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE ingredients (
    ingredient_id    SERIAL PRIMARY KEY,
    ingredient_name  VARCHAR(100) NOT NULL UNIQUE,
    unit             VARCHAR(10)  NOT NULL,
    stock_qty        NUMERIC(12,2) NOT NULL DEFAULT 0,
    reorder_level    NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (reorder_level >= 0),
    cost_per_unit    NUMERIC(10,4) NOT NULL DEFAULT 0 CHECK (cost_per_unit >= 0)
);

-- ingredients used by ONE unit of a menu item
CREATE TABLE recipes (
    item_id        INT NOT NULL REFERENCES menu_items(item_id) ON DELETE CASCADE,
    ingredient_id  INT NOT NULL REFERENCES ingredients(ingredient_id),
    qty_used       NUMERIC(12,3) NOT NULL CHECK (qty_used > 0),
    PRIMARY KEY (item_id, ingredient_id)
);

-- add-ons are offered per category; the ingredient link is optional
CREATE TABLE addons (
    addon_id       SERIAL PRIMARY KEY,
    category_id    INT NOT NULL REFERENCES categories(category_id),
    addon_name     VARCHAR(50) NOT NULL,
    price          NUMERIC(10,2) NOT NULL CHECK (price >= 0),
    ingredient_id  INT REFERENCES ingredients(ingredient_id),
    qty_used       NUMERIC(12,3) NOT NULL DEFAULT 0 CHECK (qty_used >= 0),
    is_available   BOOLEAN NOT NULL DEFAULT TRUE,
    UNIQUE (category_id, addon_name)
);

-- discounts the owner controls and the cashier applies (Senior, PWD, promo ...)
CREATE TABLE discounts (
    discount_id    SERIAL PRIMARY KEY,
    discount_name  VARCHAR(100) NOT NULL,
    discount_type  VARCHAR(10) NOT NULL CHECK (discount_type IN ('percent','fixed')),
    discount_value NUMERIC(10,2) NOT NULL CHECK (discount_value >= 0),
    is_active      BOOLEAN NOT NULL DEFAULT TRUE,
    created_by     INT NOT NULL REFERENCES users(user_id),
    CHECK (discount_type <> 'percent' OR discount_value <= 100)
);

CREATE TABLE orders (
    order_id           SERIAL PRIMARY KEY,
    client_uuid        UUID NOT NULL UNIQUE,                -- made on the device: duplicate-safe sync
    order_no           VARCHAR(20) NOT NULL UNIQUE,         -- number shown to staff/customer
    user_id            INT NOT NULL REFERENCES users(user_id),      -- cashier who took the order
    discount_id        INT REFERENCES discounts(discount_id),
    order_type         VARCHAR(10) NOT NULL CHECK (order_type IN ('dine_in','takeout')),
    status             VARCHAR(10) NOT NULL DEFAULT 'pending'
                       CHECK (status IN ('pending','preparing','ready','completed','voided')),
    is_offline         BOOLEAN NOT NULL DEFAULT FALSE,      -- taken while the internet was down
    voided_by_user_id  INT REFERENCES users(user_id),
    void_reason        VARCHAR(200),
    voided_at          TIMESTAMPTZ,
    discount_amount    NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
    total_amount       NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (total_amount >= 0),
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    synced_at          TIMESTAMPTZ,                         -- when an offline order reached the database
    CONSTRAINT chk_void CHECK ((status = 'voided') = (voided_at IS NOT NULL)
        AND (status <> 'voided' OR (void_reason IS NOT NULL AND voided_by_user_id IS NOT NULL))),
    CONSTRAINT chk_offline_synced CHECK (NOT is_offline OR synced_at IS NOT NULL)
);

-- line_total = quantity * (unit_price + this line's add-ons)   (kept by trigger)
CREATE TABLE order_items (
    order_item_id  SERIAL PRIMARY KEY,
    order_id       INT NOT NULL REFERENCES orders(order_id) ON DELETE CASCADE,
    item_id        INT NOT NULL REFERENCES menu_items(item_id),
    quantity       INT NOT NULL CHECK (quantity > 0),
    unit_price     NUMERIC(10,2) NOT NULL,
    customization  VARCHAR(200),                            -- "less sugar", "no ice" ...
    line_total     NUMERIC(10,2) NOT NULL DEFAULT 0
);

-- add-on quantity is PER UNIT of the order line
CREATE TABLE order_item_addons (
    order_item_addon_id SERIAL PRIMARY KEY,
    order_item_id       INT NOT NULL REFERENCES order_items(order_item_id) ON DELETE CASCADE,
    addon_id            INT NOT NULL REFERENCES addons(addon_id),
    quantity            INT NOT NULL DEFAULT 1 CHECK (quantity > 0),
    unit_price          NUMERIC(10,2) NOT NULL,
    UNIQUE (order_item_id, addon_id)
);

-- one payment per order (1:1 in the ERD); card / e-wallet are processed by the provider
CREATE TABLE payments (
    payment_id     SERIAL PRIMARY KEY,
    order_id       INT NOT NULL UNIQUE REFERENCES orders(order_id),
    method         VARCHAR(10) NOT NULL CHECK (method IN ('cash','ewallet','card')),
    amount_paid    NUMERIC(10,2) NOT NULL CHECK (amount_paid >= 0),
    change_given   NUMERIC(10,2) NOT NULL DEFAULT 0,
    status         VARCHAR(10) NOT NULL DEFAULT 'paid'
                   CHECK (status IN ('pending','paid','failed','refunded')),
    provider_ref   VARCHAR(100),                            -- reference from the payment provider
    paid_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    CHECK (method = 'cash' OR provider_ref IS NOT NULL)
);

-- every stock movement: stock-in, usage, waste, count, void return
CREATE TABLE inventory_logs (
    log_id         SERIAL PRIMARY KEY,
    ingredient_id  INT NOT NULL REFERENCES ingredients(ingredient_id),
    user_id        INT NOT NULL REFERENCES users(user_id),
    order_id       INT REFERENCES orders(order_id),
    log_type       VARCHAR(10) NOT NULL CHECK (log_type IN ('stock_in','usage','waste','count','void')),
    quantity       NUMERIC(12,3) NOT NULL,                  -- + added, - removed (count: actual - expected)
    unit_cost      NUMERIC(10,4),                           -- stock_in
    supplier       VARCHAR(100),                            -- stock_in
    cause          VARCHAR(200),                            -- waste
    expected_qty   NUMERIC(12,3),                           -- count
    actual_qty     NUMERIC(12,3),                           -- count
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    CHECK (log_type <> 'waste' OR cause IS NOT NULL),
    CHECK (log_type <> 'count' OR (expected_qty IS NOT NULL AND actual_qty IS NOT NULL))
);

CREATE TABLE expenses (
    expense_id     SERIAL PRIMARY KEY,
    user_id        INT NOT NULL REFERENCES users(user_id),
    category       VARCHAR(30) NOT NULL,
    description    VARCHAR(200),
    amount         NUMERIC(10,2) NOT NULL CHECK (amount >= 0),
    expense_date   DATE NOT NULL DEFAULT CURRENT_DATE
);

-- end-of-day cash report: expected cash vs counted cash (one per cashier per day)
CREATE TABLE cash_reports (
    report_id      SERIAL PRIMARY KEY,
    user_id        INT NOT NULL REFERENCES users(user_id),
    report_date    DATE NOT NULL,
    expected_cash  NUMERIC(10,2) NOT NULL CHECK (expected_cash >= 0),
    actual_cash    NUMERIC(10,2) NOT NULL CHECK (actual_cash >= 0),
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (user_id, report_date)
);

-- added for the DBA rubric: filled automatically by triggers
CREATE TABLE audit_logs (
    audit_id       BIGSERIAL PRIMARY KEY,
    table_name     VARCHAR(50) NOT NULL,
    record_id      VARCHAR(50),
    action         VARCHAR(12) NOT NULL CHECK (action IN ('INSERT','UPDATE','DELETE','LOW_STOCK')),
    old_data       JSONB,
    new_data       JSONB,
    changed_by     INT,                                      -- NOMI user (set by the procedures)
    db_user        TEXT NOT NULL DEFAULT session_user,       -- PostgreSQL login
    changed_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- =====================================================================
-- 2. INDEXES  (foreign keys are not indexed automatically in PostgreSQL)
-- =====================================================================
-- sales dashboard: every non-voided order by date, index-only scan on date + total
CREATE INDEX idx_orders_sales_date    ON orders (created_at) INCLUDE (total_amount)
    WHERE status <> 'voided';
-- kitchen queue: tiny partial index, stays fast with millions of old orders
CREATE INDEX idx_orders_active_queue  ON orders (created_at)
    WHERE status IN ('pending','preparing','ready');
CREATE INDEX idx_orders_voided        ON orders (created_at) WHERE status = 'voided';
CREATE INDEX idx_orders_user_date     ON orders (user_id, created_at);      -- cashier + cash report
CREATE INDEX idx_orders_no_prefix     ON orders (order_no varchar_pattern_ops);  -- order number lookup
CREATE INDEX idx_orders_discount      ON orders (discount_id) WHERE discount_id IS NOT NULL;

CREATE INDEX idx_order_items_order    ON order_items (order_id) INCLUDE (item_id, quantity, line_total);
CREATE INDEX idx_order_items_item     ON order_items (item_id);
CREATE INDEX idx_oia_addon            ON order_item_addons (addon_id);
CREATE INDEX idx_menu_category        ON menu_items (category_id);
CREATE INDEX idx_recipes_ingredient   ON recipes (ingredient_id);
CREATE INDEX idx_invlog_ingredient    ON inventory_logs (ingredient_id, created_at DESC);
CREATE INDEX idx_invlog_order         ON inventory_logs (order_id) WHERE order_id IS NOT NULL;
CREATE INDEX idx_expenses_date        ON expenses (expense_date);
CREATE INDEX idx_cash_reports_date    ON cash_reports (report_date);
CREATE INDEX idx_audit_record         ON audit_logs (table_name, record_id);
CREATE INDEX idx_audit_date           ON audit_logs (changed_at);
-- payments.order_id, orders.client_uuid, orders.order_no are already indexed by their UNIQUE constraints

-- =====================================================================
-- 3. INTERNAL HELPERS (not granted to any application role)
-- =====================================================================
-- Discount value for a subtotal (percent or fixed, never more than the subtotal)
CREATE FUNCTION fn_discount_amount(p_discount_id INT, p_subtotal NUMERIC)
RETURNS NUMERIC
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT COALESCE((
        SELECT LEAST(p_subtotal,
                     CASE d.discount_type WHEN 'percent' THEN ROUND(p_subtotal * d.discount_value / 100, 2)
                                          ELSE d.discount_value END)
        FROM discounts d WHERE d.discount_id = p_discount_id), 0);
$$;

-- Ingredients consumed by an order = recipes of its items + its add-ons
CREATE FUNCTION fn_order_ingredient_usage(p_order_id INT)
RETURNS TABLE (ingredient_id INT, used NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT u.ingredient_id, SUM(u.used)
    FROM (
        SELECT r.ingredient_id, r.qty_used * oi.quantity AS used
        FROM order_items oi JOIN recipes r ON r.item_id = oi.item_id
        WHERE oi.order_id = p_order_id
        UNION ALL
        SELECT a.ingredient_id, a.qty_used * oia.quantity * oi.quantity
        FROM order_items oi
        JOIN order_item_addons oia ON oia.order_item_id = oi.order_item_id
        JOIN addons a ON a.addon_id = oia.addon_id
        WHERE oi.order_id = p_order_id AND a.ingredient_id IS NOT NULL
    ) u
    GROUP BY u.ingredient_id;
$$;

-- Checks that the NOMI user is active and has one of the allowed roles
CREATE FUNCTION fn_assert_role(p_user_id INT, p_roles TEXT[])
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_role VARCHAR;
BEGIN
    SELECT u.role INTO v_role FROM users u WHERE u.user_id = p_user_id AND u.is_active;
    IF v_role IS NULL THEN
        RAISE EXCEPTION 'User % not found or inactive', p_user_id USING ERRCODE = '28000';
    END IF;
    IF NOT (v_role = ANY (p_roles)) THEN
        RAISE EXCEPTION 'Role "%" is not allowed to do this', v_role USING ERRCODE = '42501';
    END IF;
    PERFORM set_config('nomi.user_id', p_user_id::TEXT, true);   -- read by the audit trigger
END $$;

-- =====================================================================
-- 4. TRIGGERS
-- =====================================================================
-- 4.1 AUTOMATIC ORDER NUMBER  (YYMMDD-0000123), unless the offline device supplied one
CREATE FUNCTION fn_trg_order_no() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.order_no IS NULL THEN
        NEW.order_no := to_char(NEW.created_at, 'YYMMDD') || '-' || lpad(NEW.order_id::TEXT, 7, '0');
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_order_no BEFORE INSERT ON orders
    FOR EACH ROW EXECUTE FUNCTION fn_trg_order_no();

-- 4.2 AUDIT LOGGING (generic)
CREATE FUNCTION fn_trg_audit() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_by INT := NULLIF(current_setting('nomi.user_id', true), '')::INT;
        v_row JSONB;
BEGIN
    IF TG_OP = 'DELETE' THEN v_row := to_jsonb(OLD); ELSE v_row := to_jsonb(NEW); END IF;
    INSERT INTO audit_logs (table_name, record_id, action, old_data, new_data, changed_by)
    VALUES (TG_TABLE_NAME, v_row ->> TG_ARGV[0], TG_OP,
            CASE WHEN TG_OP IN ('UPDATE','DELETE') THEN to_jsonb(OLD) - 'password_hash' END,
            CASE WHEN TG_OP IN ('INSERT','UPDATE') THEN to_jsonb(NEW) - 'password_hash' END,
            v_by);
    RETURN NULL;
END $$;

CREATE TRIGGER trg_audit_users     AFTER INSERT OR UPDATE OR DELETE ON users
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('user_id');
CREATE TRIGGER trg_audit_menu      AFTER INSERT OR UPDATE OR DELETE ON menu_items
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('item_id');
CREATE TRIGGER trg_audit_addons    AFTER INSERT OR UPDATE OR DELETE ON addons
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('addon_id');
CREATE TRIGGER trg_audit_discounts AFTER INSERT OR UPDATE OR DELETE ON discounts
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('discount_id');
CREATE TRIGGER trg_audit_expenses  AFTER INSERT OR UPDATE OR DELETE ON expenses
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('expense_id');
CREATE TRIGGER trg_audit_payments  AFTER INSERT OR UPDATE OR DELETE ON payments
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('payment_id');
CREATE TRIGGER trg_audit_cash      AFTER INSERT OR UPDATE OR DELETE ON cash_reports
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('report_id');
CREATE TRIGGER trg_audit_ingr_ins  AFTER INSERT OR DELETE ON ingredients
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('ingredient_id');
-- stock levels are already tracked by inventory_logs; audit only definition changes
CREATE TRIGGER trg_audit_ingr_upd  AFTER UPDATE ON ingredients
    FOR EACH ROW WHEN (OLD.ingredient_name IS DISTINCT FROM NEW.ingredient_name
                    OR OLD.reorder_level   IS DISTINCT FROM NEW.reorder_level
                    OR OLD.cost_per_unit   IS DISTINCT FROM NEW.cost_per_unit)
    EXECUTE FUNCTION fn_trg_audit('ingredient_id');
CREATE TRIGGER trg_audit_orders    AFTER UPDATE ON orders
    FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
    EXECUTE FUNCTION fn_trg_audit('order_id');

-- 4.3 AUTOMATIC CALCULATIONS: line totals, discount and order total
CREATE FUNCTION fn_trg_line_total() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    NEW.line_total := NEW.quantity * (NEW.unit_price + COALESCE(
        (SELECT SUM(a.unit_price * a.quantity) FROM order_item_addons a
          WHERE a.order_item_id = NEW.order_item_id), 0));
    RETURN NEW;
END $$;
CREATE TRIGGER trg_line_total BEFORE INSERT OR UPDATE ON order_items
    FOR EACH ROW EXECUTE FUNCTION fn_trg_line_total();

CREATE FUNCTION fn_trg_addon_recalc() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN   -- touching the parent line re-fires fn_trg_line_total
    UPDATE order_items SET quantity = quantity
     WHERE order_item_id = COALESCE(NEW.order_item_id, OLD.order_item_id);
    RETURN NULL;
END $$;
CREATE TRIGGER trg_addon_recalc AFTER INSERT OR UPDATE OR DELETE ON order_item_addons
    FOR EACH ROW EXECUTE FUNCTION fn_trg_addon_recalc();

CREATE FUNCTION fn_trg_order_total() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE v_id INT := COALESCE(NEW.order_id, OLD.order_id);
        v_sub NUMERIC; v_disc NUMERIC; v_did INT;
BEGIN
    SELECT COALESCE(SUM(oi.line_total), 0) INTO v_sub FROM order_items oi WHERE oi.order_id = v_id;
    SELECT o.discount_id INTO v_did FROM orders o WHERE o.order_id = v_id;
    v_disc := fn_discount_amount(v_did, v_sub);
    UPDATE orders SET discount_amount = v_disc, total_amount = v_sub - v_disc WHERE order_id = v_id;
    RETURN NULL;
END $$;
CREATE TRIGGER trg_order_total AFTER INSERT OR UPDATE OR DELETE ON order_items
    FOR EACH ROW EXECUTE FUNCTION fn_trg_order_total();

-- 4.4 DATA VALIDATION: allowed order status flow
CREATE FUNCTION fn_trg_status_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.status IN ('completed','voided') THEN
        RAISE EXCEPTION 'Order % is already % and cannot change status', OLD.order_no, OLD.status;
    END IF;
    IF (OLD.status, NEW.status) NOT IN (('pending','preparing'), ('preparing','ready'),
        ('ready','completed'), ('pending','voided'), ('preparing','voided'), ('ready','voided')) THEN
        RAISE EXCEPTION 'Invalid status change: % -> %', OLD.status, NEW.status;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_status_guard BEFORE UPDATE OF status ON orders
    FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
    EXECUTE FUNCTION fn_trg_status_guard();

-- 4.5 INVENTORY ADJUSTMENT: deduct ingredients as each order line / add-on is saved
CREATE FUNCTION fn_trg_deduct_item() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_user INT;
BEGIN
    SELECT o.user_id INTO v_user FROM orders o WHERE o.order_id = NEW.order_id;
    WITH upd AS (
        UPDATE ingredients i SET stock_qty = i.stock_qty - r.qty_used * NEW.quantity
          FROM recipes r
         WHERE r.item_id = NEW.item_id AND r.ingredient_id = i.ingredient_id
        RETURNING i.ingredient_id, r.qty_used * NEW.quantity AS used
    )
    INSERT INTO inventory_logs (ingredient_id, user_id, order_id, log_type, quantity)
    SELECT upd.ingredient_id, v_user, NEW.order_id, 'usage', -upd.used FROM upd;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_deduct_item AFTER INSERT ON order_items
    FOR EACH ROW EXECUTE FUNCTION fn_trg_deduct_item();

CREATE FUNCTION fn_trg_deduct_addon() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_ing INT; v_qty NUMERIC; v_used NUMERIC; v_order INT; v_user INT;
BEGIN
    SELECT a.ingredient_id, a.qty_used, oi.quantity, oi.order_id, o.user_id
      INTO v_ing, v_qty, v_used, v_order, v_user
      FROM addons a, order_items oi JOIN orders o ON o.order_id = oi.order_id
     WHERE a.addon_id = NEW.addon_id AND oi.order_item_id = NEW.order_item_id;
    IF v_ing IS NOT NULL AND v_qty > 0 THEN
        v_used := v_qty * NEW.quantity * v_used;        -- v_used held the line quantity
        UPDATE ingredients SET stock_qty = stock_qty - v_used WHERE ingredient_id = v_ing;
        INSERT INTO inventory_logs (ingredient_id, user_id, order_id, log_type, quantity)
        VALUES (v_ing, v_user, v_order, 'usage', -v_used);
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_deduct_addon AFTER INSERT ON order_item_addons
    FOR EACH ROW EXECUTE FUNCTION fn_trg_deduct_addon();

-- 4.6 INVENTORY ADJUSTMENT: a voided order returns its ingredients
CREATE FUNCTION fn_trg_restore_stock() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    WITH upd AS (
        UPDATE ingredients i SET stock_qty = i.stock_qty + u.used
          FROM fn_order_ingredient_usage(NEW.order_id) u
         WHERE i.ingredient_id = u.ingredient_id
        RETURNING i.ingredient_id, u.used
    )
    INSERT INTO inventory_logs (ingredient_id, user_id, order_id, log_type, quantity)
    SELECT upd.ingredient_id, NEW.voided_by_user_id, NEW.order_id, 'void', upd.used FROM upd;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_restore_stock AFTER UPDATE OF status ON orders
    FOR EACH ROW WHEN (NEW.status = 'voided' AND OLD.status <> 'voided')
    EXECUTE FUNCTION fn_trg_restore_stock();

-- 4.7 TRANSACTION MONITORING: low-stock alert
CREATE FUNCTION fn_trg_low_stock() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    INSERT INTO audit_logs (table_name, record_id, action, old_data, new_data)
    VALUES ('ingredients', NEW.ingredient_id::TEXT, 'LOW_STOCK', to_jsonb(OLD), to_jsonb(NEW));
    RAISE NOTICE 'LOW STOCK: % (% % left, reorder level %)',
        NEW.ingredient_name, NEW.stock_qty, NEW.unit, NEW.reorder_level;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_low_stock AFTER UPDATE OF stock_qty ON ingredients
    FOR EACH ROW WHEN (NEW.stock_qty <= NEW.reorder_level AND OLD.stock_qty > OLD.reorder_level)
    EXECUTE FUNCTION fn_trg_low_stock();

-- 4.8 KITCHEN QUEUE REFRESH (NFR: new orders reach the kitchen within 5 seconds)
-- The kitchen screen does LISTEN nomi_orders and reloads fn_kitchen_queue() when notified.
CREATE FUNCTION fn_trg_notify_order() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_notify('nomi_orders',
        json_build_object('order_id', NEW.order_id, 'order_no', NEW.order_no, 'status', NEW.status)::TEXT);
    RETURN NULL;
END $$;
CREATE TRIGGER trg_notify_order AFTER INSERT OR UPDATE OF status ON orders
    FOR EACH ROW EXECUTE FUNCTION fn_trg_notify_order();

-- =====================================================================
-- 5. FUNCTIONS FOR DATA RETRIEVAL
-- =====================================================================
CREATE FUNCTION fn_login(p_username VARCHAR, p_password TEXT)
RETURNS TABLE (user_id INT, full_name VARCHAR, role VARCHAR)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT u.user_id, u.full_name, u.role FROM users u
    WHERE u.username = lower(p_username) AND u.is_active
      AND u.password_hash = crypt(p_password, u.password_hash);
$$;

CREATE FUNCTION fn_get_menu(p_category_id INT DEFAULT NULL)
RETURNS TABLE (item_id INT, item_name VARCHAR, category_name VARCHAR, price NUMERIC, is_available BOOLEAN)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT m.item_id, m.item_name, c.category_name, m.price, m.is_available
    FROM menu_items m JOIN categories c ON c.category_id = m.category_id
    WHERE p_category_id IS NULL OR m.category_id = p_category_id
    ORDER BY c.category_name, m.item_name;
$$;

CREATE FUNCTION fn_search_menu(p_keyword TEXT)
RETURNS TABLE (item_id INT, item_name VARCHAR, category_name VARCHAR, price NUMERIC, is_available BOOLEAN)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT m.item_id, m.item_name, c.category_name, m.price, m.is_available
    FROM menu_items m JOIN categories c ON c.category_id = m.category_id
    WHERE m.item_name ILIKE '%' || p_keyword || '%'
    ORDER BY m.item_name;
$$;

CREATE FUNCTION fn_get_addons(p_item_id INT)
RETURNS TABLE (addon_id INT, addon_name VARCHAR, price NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT a.addon_id, a.addon_name, a.price
    FROM menu_items m JOIN addons a ON a.category_id = m.category_id
    WHERE m.item_id = p_item_id AND a.is_available
    ORDER BY a.addon_name;
$$;

CREATE FUNCTION fn_get_discounts()
RETURNS TABLE (discount_id INT, discount_name VARCHAR, discount_type VARCHAR, discount_value NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT d.discount_id, d.discount_name, d.discount_type, d.discount_value
    FROM discounts d WHERE d.is_active ORDER BY d.discount_name;
$$;

-- total and discount BEFORE saving (the POS screen); same JSON as sp_create_order
CREATE FUNCTION fn_preview_order(p_items JSONB, p_discount_id INT DEFAULT NULL)
RETURNS TABLE (subtotal NUMERIC, discount_amount NUMERIC, total NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    WITH lines AS (
        SELECT j.quantity * (m.price + COALESCE((
                   SELECT SUM(a.price * COALESCE((ad ->> 'quantity')::INT, 1))
                   FROM jsonb_array_elements(COALESCE(j.addons, '[]'::jsonb)) ad
                   JOIN addons a ON a.addon_id = (ad ->> 'addon_id')::INT), 0)) AS line
        FROM jsonb_to_recordset(p_items) AS j(item_id INT, quantity INT, addons JSONB)
        JOIN menu_items m ON m.item_id = j.item_id
    ), s AS (SELECT COALESCE(SUM(line), 0) AS sub FROM lines)
    SELECT s.sub, fn_discount_amount(p_discount_id, s.sub), s.sub - fn_discount_amount(p_discount_id, s.sub)
    FROM s;
$$;

-- recomputes a saved order's total from its lines (used to verify stored totals)
CREATE FUNCTION fn_calculate_order_total(p_order_id INT)
RETURNS NUMERIC
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT s.sub - fn_discount_amount((SELECT o.discount_id FROM orders o WHERE o.order_id = p_order_id), s.sub)
    FROM (SELECT COALESCE(SUM(oi.quantity * (oi.unit_price + COALESCE(
              (SELECT SUM(a.unit_price * a.quantity) FROM order_item_addons a
                WHERE a.order_item_id = oi.order_item_id), 0))), 0) AS sub
          FROM order_items oi WHERE oi.order_id = p_order_id) s;
$$;

CREATE FUNCTION fn_order_details(p_order_id INT)
RETURNS TABLE (order_item_id INT, item_name VARCHAR, quantity INT, unit_price NUMERIC,
               addon_list TEXT, customization VARCHAR, line_total NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT oi.order_item_id, m.item_name, oi.quantity, oi.unit_price,
           (SELECT string_agg(a.addon_name || CASE WHEN x.quantity > 1 THEN ' x' || x.quantity ELSE '' END,
                              ', ' ORDER BY a.addon_name)
              FROM order_item_addons x JOIN addons a ON a.addon_id = x.addon_id
             WHERE x.order_item_id = oi.order_item_id),
           oi.customization, oi.line_total
    FROM order_items oi JOIN menu_items m ON m.item_id = oi.item_id
    WHERE oi.order_id = p_order_id
    ORDER BY oi.order_item_id;
$$;

-- bill / receipt header for one order
CREATE FUNCTION fn_order_summary(p_order_id INT)
RETURNS TABLE (order_no VARCHAR, created_at TIMESTAMPTZ, cashier VARCHAR, order_type VARCHAR, status VARCHAR,
               subtotal NUMERIC, discount_name VARCHAR, discount_amount NUMERIC, total_amount NUMERIC,
               method VARCHAR, amount_paid NUMERIC, change_given NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.order_no, o.created_at, u.full_name, o.order_type, o.status,
           o.total_amount + o.discount_amount, d.discount_name, o.discount_amount, o.total_amount,
           p.method, p.amount_paid, p.change_given
    FROM orders o
    JOIN users u ON u.user_id = o.user_id
    LEFT JOIN discounts d ON d.discount_id = o.discount_id
    LEFT JOIN payments p ON p.order_id = o.order_id
    WHERE o.order_id = p_order_id;
$$;

CREATE FUNCTION fn_kitchen_queue()
RETURNS TABLE (order_id INT, order_no VARCHAR, order_type VARCHAR, status VARCHAR, created_at TIMESTAMPTZ, items TEXT)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.order_id, o.order_no, o.order_type, o.status, o.created_at,
           (SELECT string_agg(oi.quantity || 'x ' || m.item_name
                              || COALESCE(' (' || oi.customization || ')', ''), ', ' ORDER BY oi.order_item_id)
              FROM order_items oi JOIN menu_items m ON m.item_id = oi.item_id
             WHERE oi.order_id = o.order_id)
    FROM orders o
    WHERE o.status IN ('pending','preparing','ready')
    ORDER BY o.created_at;
$$;

-- find orders by number prefix, status and date range
CREATE FUNCTION fn_search_orders(p_order_no VARCHAR DEFAULT NULL, p_status VARCHAR DEFAULT NULL,
                                 p_from DATE DEFAULT NULL, p_to DATE DEFAULT NULL, p_limit INT DEFAULT 50)
RETURNS TABLE (order_id INT, order_no VARCHAR, order_type VARCHAR, status VARCHAR,
               total_amount NUMERIC, created_at TIMESTAMPTZ)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.order_id, o.order_no, o.order_type, o.status, o.total_amount, o.created_at
    FROM orders o
    WHERE (p_order_no IS NULL OR o.order_no LIKE p_order_no || '%')
      AND (p_status   IS NULL OR o.status = p_status)
      AND (p_from     IS NULL OR o.created_at >= p_from)
      AND (p_to       IS NULL OR o.created_at <  p_to + 1)
    ORDER BY o.created_at DESC
    LIMIT p_limit;
$$;

-- ----- dashboard (sales = every order that was not voided) -----
CREATE FUNCTION fn_sales_report(p_from DATE, p_to DATE)
RETURNS TABLE (sales_date DATE, total_orders BIGINT, total_sales NUMERIC, avg_order NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.created_at::date, COUNT(*), SUM(o.total_amount), ROUND(AVG(o.total_amount), 2)
    FROM orders o
    WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY o.created_at::date
    ORDER BY 1;
$$;

CREATE FUNCTION fn_sales_by_category(p_from DATE, p_to DATE)
RETURNS TABLE (category_name VARCHAR, units_sold BIGINT, revenue NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT c.category_name, SUM(oi.quantity), SUM(oi.line_total)
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    JOIN menu_items m   ON m.item_id = oi.item_id
    JOIN categories c   ON c.category_id = m.category_id
    WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY c.category_name
    ORDER BY 3 DESC;
$$;

CREATE FUNCTION fn_sales_by_order_type(p_from DATE, p_to DATE)
RETURNS TABLE (order_type VARCHAR, total_orders BIGINT, total_sales NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.order_type, COUNT(*), SUM(o.total_amount)
    FROM orders o
    WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY o.order_type
    ORDER BY 3 DESC;
$$;

CREATE FUNCTION fn_sales_by_payment(p_from DATE, p_to DATE)
RETURNS TABLE (method VARCHAR, total_orders BIGINT, total_sales NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT p.method, COUNT(*), SUM(o.total_amount)
    FROM orders o JOIN payments p ON p.order_id = o.order_id
    WHERE o.status <> 'voided' AND p.status = 'paid'
      AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY p.method
    ORDER BY 3 DESC;
$$;

CREATE FUNCTION fn_sales_by_hour(p_from DATE, p_to DATE)
RETURNS TABLE (hour_of_day INT, total_orders BIGINT, total_sales NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT EXTRACT(HOUR FROM o.created_at)::INT, COUNT(*), SUM(o.total_amount)
    FROM orders o
    WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY 1
    ORDER BY 1;
$$;

CREATE FUNCTION fn_best_sellers(p_from DATE, p_to DATE, p_limit INT DEFAULT 10)
RETURNS TABLE (item_name VARCHAR, units_sold BIGINT, revenue NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT m.item_name, SUM(oi.quantity), SUM(oi.line_total)
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    JOIN menu_items m   ON m.item_id = oi.item_id
    WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY m.item_name
    ORDER BY 2 DESC
    LIMIT p_limit;
$$;

CREATE FUNCTION fn_addon_sales(p_from DATE, p_to DATE)
RETURNS TABLE (addon_name VARCHAR, times_ordered BIGINT, addon_revenue NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT a.addon_name, SUM(x.quantity * oi.quantity), SUM(x.unit_price * x.quantity * oi.quantity)
    FROM orders o
    JOIN order_items oi      ON oi.order_id = o.order_id
    JOIN order_item_addons x ON x.order_item_id = oi.order_item_id
    JOIN addons a            ON a.addon_id = x.addon_id
    WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY a.addon_name
    ORDER BY 3 DESC;
$$;

CREATE FUNCTION fn_voided_orders(p_from DATE, p_to DATE)
RETURNS TABLE (order_no VARCHAR, created_at TIMESTAMPTZ, total_amount NUMERIC, void_reason VARCHAR,
               voided_by VARCHAR, voided_at TIMESTAMPTZ)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.order_no, o.created_at, o.total_amount, o.void_reason, u.full_name, o.voided_at
    FROM orders o JOIN users u ON u.user_id = o.voided_by_user_id
    WHERE o.status = 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    ORDER BY o.created_at DESC;
$$;

-- sales, food cost (items + add-ons at current ingredient cost), expenses, net profit
CREATE FUNCTION fn_profit_report(p_from DATE, p_to DATE)
RETURNS TABLE (total_sales NUMERIC, food_cost NUMERIC, gross_profit NUMERIC,
               total_expenses NUMERIC, net_profit NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    WITH s AS (
        SELECT COALESCE(SUM(o.total_amount), 0) AS v FROM orders o
        WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    ), c AS (
        SELECT COALESCE(SUM(x.cost), 0) AS v FROM (
            SELECT r.qty_used * i.cost_per_unit * oi.quantity AS cost
            FROM orders o
            JOIN order_items oi ON oi.order_id = o.order_id
            JOIN recipes r      ON r.item_id = oi.item_id
            JOIN ingredients i  ON i.ingredient_id = r.ingredient_id
            WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
            UNION ALL
            SELECT a.qty_used * i.cost_per_unit * oia.quantity * oi.quantity
            FROM orders o
            JOIN order_items oi        ON oi.order_id = o.order_id
            JOIN order_item_addons oia ON oia.order_item_id = oi.order_item_id
            JOIN addons a              ON a.addon_id = oia.addon_id
            JOIN ingredients i         ON i.ingredient_id = a.ingredient_id
            WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
        ) x
    ), e AS (
        SELECT COALESCE(SUM(ex.amount), 0) AS v FROM expenses ex
        WHERE ex.expense_date BETWEEN p_from AND p_to
    )
    SELECT s.v, c.v, s.v - c.v, e.v, s.v - c.v - e.v FROM s, c, e;
$$;

CREATE FUNCTION fn_low_stock()
RETURNS TABLE (ingredient_id INT, ingredient_name VARCHAR, stock_qty NUMERIC, reorder_level NUMERIC, unit VARCHAR)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT i.ingredient_id, i.ingredient_name, i.stock_qty, i.reorder_level, i.unit
    FROM ingredients i WHERE i.stock_qty <= i.reorder_level
    ORDER BY i.ingredient_name;
$$;

CREATE FUNCTION fn_item_cost()
RETURNS TABLE (item_name VARCHAR, price NUMERIC, food_cost NUMERIC, gross_margin NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT m.item_name, m.price, SUM(r.qty_used * i.cost_per_unit),
           m.price - SUM(r.qty_used * i.cost_per_unit)
    FROM menu_items m
    JOIN recipes r     ON r.item_id = m.item_id
    JOIN ingredients i ON i.ingredient_id = r.ingredient_id
    GROUP BY m.item_id, m.item_name, m.price
    ORDER BY m.item_name;
$$;

-- stock counts: expected vs actual
CREATE FUNCTION fn_stock_count_variance(p_from DATE, p_to DATE)
RETURNS TABLE (counted_at TIMESTAMPTZ, ingredient_name VARCHAR, expected_qty NUMERIC, actual_qty NUMERIC,
               variance NUMERIC, counted_by VARCHAR)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT l.created_at, i.ingredient_name, l.expected_qty, l.actual_qty, l.actual_qty - l.expected_qty, u.full_name
    FROM inventory_logs l
    JOIN ingredients i ON i.ingredient_id = l.ingredient_id
    JOIN users u       ON u.user_id = l.user_id
    WHERE l.log_type = 'count' AND l.created_at >= p_from AND l.created_at < p_to + 1
    ORDER BY l.created_at DESC;
$$;

-- cash the cashier should have for a day = cash received minus change, voided orders excluded
CREATE FUNCTION fn_cash_expected(p_user_id INT, p_date DATE)
RETURNS NUMERIC
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT COALESCE(SUM(p.amount_paid - p.change_given), 0)
    FROM orders o JOIN payments p ON p.order_id = o.order_id
    WHERE o.user_id = p_user_id AND o.created_at >= p_date AND o.created_at < p_date + 1
      AND o.status <> 'voided' AND p.method = 'cash' AND p.status = 'paid';
$$;

CREATE FUNCTION fn_cash_reports(p_from DATE, p_to DATE)
RETURNS TABLE (report_id INT, report_date DATE, cashier VARCHAR, expected_cash NUMERIC,
               actual_cash NUMERIC, variance NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT c.report_id, c.report_date, u.full_name, c.expected_cash, c.actual_cash,
           c.actual_cash - c.expected_cash
    FROM cash_reports c JOIN users u ON u.user_id = c.user_id
    WHERE c.report_date BETWEEN p_from AND p_to
    ORDER BY c.report_date DESC, u.full_name;
$$;

CREATE FUNCTION fn_audit_report(p_from DATE, p_to DATE, p_table VARCHAR DEFAULT NULL, p_limit INT DEFAULT 100)
RETURNS TABLE (audit_id BIGINT, changed_at TIMESTAMPTZ, table_name VARCHAR, record_id VARCHAR,
               action VARCHAR, changed_by INT, db_user TEXT)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT a.audit_id, a.changed_at, a.table_name, a.record_id, a.action, a.changed_by, a.db_user
    FROM audit_logs a
    WHERE a.changed_at >= p_from AND a.changed_at < p_to + 1
      AND (p_table IS NULL OR a.table_name = p_table)
    ORDER BY a.changed_at DESC
    LIMIT p_limit;
$$;

-- =====================================================================
-- 6. STORED PROCEDURES (all create / update / delete operations)
-- Every procedure validates its input, raises clear exceptions and runs as one
-- transaction: any error rolls the whole CALL back (no half-saved orders).
-- =====================================================================

-- ---- orders -----------------------------------------------------------
-- internal: adds items (+ add-ons) from JSON to an order
-- p_items = [{"item_id":3,"quantity":2,"customization":"less sugar","addons":[{"addon_id":1,"quantity":1}]}]
CREATE PROCEDURE sp_add_order_items(p_order_id INT, p_items JSONB)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_item JSONB; v_addon JSONB; v_menu menu_items%ROWTYPE; v_ad addons%ROWTYPE;
    v_oi INT; v_qty INT;
BEGIN
    IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'An order must contain at least one item';
    END IF;
    FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
        v_qty := (v_item ->> 'quantity')::INT;
        IF v_qty IS NULL OR v_qty <= 0 THEN
            RAISE EXCEPTION 'Invalid quantity for item %', v_item ->> 'item_id';
        END IF;
        SELECT * INTO v_menu FROM menu_items WHERE item_id = (v_item ->> 'item_id')::INT;
        IF NOT FOUND THEN RAISE EXCEPTION 'Menu item % does not exist', v_item ->> 'item_id'; END IF;
        IF NOT v_menu.is_available THEN RAISE EXCEPTION '% is currently unavailable', v_menu.item_name; END IF;

        INSERT INTO order_items (order_id, item_id, quantity, unit_price, customization)
        VALUES (p_order_id, v_menu.item_id, v_qty, v_menu.price, NULLIF(v_item ->> 'customization', ''))
        RETURNING order_item_id INTO v_oi;

        FOR v_addon IN SELECT * FROM jsonb_array_elements(COALESCE(v_item -> 'addons', '[]'::jsonb)) LOOP
            SELECT * INTO v_ad FROM addons WHERE addon_id = (v_addon ->> 'addon_id')::INT;
            IF NOT FOUND OR NOT v_ad.is_available OR v_ad.category_id <> v_menu.category_id THEN
                RAISE EXCEPTION 'Add-on % is not available for %', v_addon ->> 'addon_id', v_menu.item_name;
            END IF;
            INSERT INTO order_item_addons (order_item_id, addon_id, quantity, unit_price)
            VALUES (v_oi, v_ad.addon_id, COALESCE((v_addon ->> 'quantity')::INT, 1), v_ad.price);
        END LOOP;
    END LOOP;
END $$;

-- cashier: saves the order AND its payment in one transaction, returns the change.
--   online POS : goes to the kitchen queue as 'pending'
--   offline POS: p_is_offline = TRUE, cash only, saved as 'completed' (already served by hand).
--                Calling it again with the same client_uuid is safe: no duplicate order.
CREATE PROCEDURE sp_create_order(p_user_id INT, p_order_type VARCHAR, p_discount_id INT, p_items JSONB,
        p_payment_method VARCHAR, p_amount_paid NUMERIC, p_provider_ref VARCHAR DEFAULT NULL,
        p_client_uuid UUID DEFAULT NULL, p_is_offline BOOLEAN DEFAULT FALSE,
        p_created_at TIMESTAMPTZ DEFAULT NULL, p_order_no VARCHAR DEFAULT NULL,
        INOUT p_order_id INT DEFAULT NULL, INOUT p_change NUMERIC DEFAULT 0)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_uuid UUID := COALESCE(p_client_uuid, gen_random_uuid());
        v_total NUMERIC;
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['cashier','owner']);
    IF p_order_type NOT IN ('dine_in','takeout') THEN
        RAISE EXCEPTION 'Order type must be dine_in or takeout (got %)', p_order_type;
    END IF;
    IF p_payment_method NOT IN ('cash','ewallet','card') THEN
        RAISE EXCEPTION 'Payment method must be cash, ewallet or card';
    END IF;
    IF p_is_offline AND p_payment_method <> 'cash' THEN
        RAISE EXCEPTION 'Offline orders accept cash only';
    END IF;
    IF p_discount_id IS NOT NULL AND NOT EXISTS
       (SELECT 1 FROM discounts WHERE discount_id = p_discount_id AND is_active) THEN
        RAISE EXCEPTION 'Discount % does not exist or is not active', p_discount_id;
    END IF;

    -- already saved (duplicate sync)? return the existing order
    SELECT o.order_id INTO p_order_id FROM orders o WHERE o.client_uuid = v_uuid;
    IF FOUND THEN
        SELECT COALESCE(p.change_given, 0) INTO p_change FROM payments p WHERE p.order_id = p_order_id;
        RETURN;
    END IF;

    INSERT INTO orders (client_uuid, order_no, user_id, discount_id, order_type, status, is_offline,
                        created_at, synced_at)
    VALUES (v_uuid, NULLIF(trim(p_order_no), ''), p_user_id, p_discount_id, p_order_type,
            CASE WHEN p_is_offline THEN 'completed' ELSE 'pending' END, p_is_offline,
            COALESCE(p_created_at, now()), CASE WHEN p_is_offline THEN now() END)
    RETURNING order_id INTO p_order_id;

    CALL sp_add_order_items(p_order_id, p_items);     -- totals + stock deduction happen via triggers

    SELECT o.total_amount INTO v_total FROM orders o WHERE o.order_id = p_order_id;
    IF p_amount_paid IS NULL OR p_amount_paid < v_total THEN
        RAISE EXCEPTION 'Amount paid (%) is less than the total (%)', p_amount_paid, v_total;
    END IF;
    IF p_payment_method <> 'cash' THEN
        IF p_amount_paid <> v_total THEN RAISE EXCEPTION 'Card and e-wallet payments must equal the total (%)', v_total; END IF;
        IF COALESCE(trim(p_provider_ref), '') = '' THEN RAISE EXCEPTION 'Provider reference is required for % payments', p_payment_method; END IF;
    END IF;
    p_change := CASE WHEN p_payment_method = 'cash' THEN p_amount_paid - v_total ELSE 0 END;

    INSERT INTO payments (order_id, method, amount_paid, change_given, status, provider_ref, paid_at)
    VALUES (p_order_id, p_payment_method, p_amount_paid, p_change, 'paid', p_provider_ref,
            COALESCE(p_created_at, now()));
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'Order number "%" is already used', p_order_no;
END $$;

-- kitchen / cashier / owner: pending > preparing > ready > completed
CREATE PROCEDURE sp_update_order_status(p_order_id INT, p_new_status VARCHAR, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['kitchen','cashier','owner']);
    IF p_new_status NOT IN ('preparing','ready','completed') THEN
        RAISE EXCEPTION 'Status must be preparing, ready or completed (use sp_void_order to void)';
    END IF;
    UPDATE orders SET status = p_new_status WHERE order_id = p_order_id;    -- guarded by trigger
    IF NOT FOUND THEN RAISE EXCEPTION 'Order % does not exist', p_order_id; END IF;
END $$;

-- cashier / owner: void an order before it is completed. A reason is required.
-- The trigger returns the ingredients; the order is excluded from all sales reports.
CREATE PROCEDURE sp_void_order(p_order_id INT, p_user_id INT, p_reason VARCHAR)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['cashier','owner']);
    IF COALESCE(trim(p_reason), '') = '' THEN RAISE EXCEPTION 'A reason is required to void an order'; END IF;
    UPDATE orders SET status = 'voided', voided_by_user_id = p_user_id,
           void_reason = trim(p_reason), voided_at = now()
     WHERE order_id = p_order_id;                                          -- guarded by trigger
    IF NOT FOUND THEN RAISE EXCEPTION 'Order % does not exist', p_order_id; END IF;
    UPDATE payments SET status = 'refunded' WHERE order_id = p_order_id AND status = 'paid';
END $$;

-- end-of-day cash report: the database computes the expected cash
CREATE PROCEDURE sp_create_cash_report(p_user_id INT, p_report_date DATE, p_actual_cash NUMERIC,
        INOUT p_report_id INT DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['cashier','owner']);
    IF p_report_date IS NULL OR p_report_date > CURRENT_DATE THEN RAISE EXCEPTION 'Report date cannot be in the future'; END IF;
    IF p_actual_cash IS NULL OR p_actual_cash < 0 THEN RAISE EXCEPTION 'Counted cash cannot be negative'; END IF;
    INSERT INTO cash_reports (user_id, report_date, expected_cash, actual_cash)
    VALUES (p_user_id, p_report_date, fn_cash_expected(p_user_id, p_report_date), p_actual_cash)
    RETURNING report_id INTO p_report_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'A cash report for % already exists for this cashier', p_report_date;
END $$;

-- ---- menu, add-ons, recipes, discounts ----------------------------------
CREATE PROCEDURE sp_create_menu_item(p_category_id INT, p_item_name VARCHAR, p_price NUMERIC,
        p_user_id INT, INOUT p_item_id INT DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF COALESCE(trim(p_item_name), '') = '' THEN RAISE EXCEPTION 'Item name is required'; END IF;
    IF p_price IS NULL OR p_price < 0 THEN RAISE EXCEPTION 'Price must be zero or more'; END IF;
    INSERT INTO menu_items (category_id, item_name, price) VALUES (p_category_id, trim(p_item_name), p_price)
    RETURNING item_id INTO p_item_id;
EXCEPTION WHEN foreign_key_violation THEN
    RAISE EXCEPTION 'Category % does not exist', p_category_id;
END $$;

CREATE PROCEDURE sp_update_menu_item(p_item_id INT, p_category_id INT, p_item_name VARCHAR,
        p_price NUMERIC, p_is_available BOOLEAN, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_price IS NULL OR p_price < 0 THEN RAISE EXCEPTION 'Price must be zero or more'; END IF;
    UPDATE menu_items SET category_id = p_category_id, item_name = trim(p_item_name),
           price = p_price, is_available = p_is_available
     WHERE item_id = p_item_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Menu item % does not exist', p_item_id; END IF;
EXCEPTION WHEN foreign_key_violation THEN
    RAISE EXCEPTION 'Category % does not exist', p_category_id;
END $$;

-- deletes the item, or hides it when it already has sales history
CREATE PROCEDURE sp_delete_menu_item(p_item_id INT, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF NOT EXISTS (SELECT 1 FROM menu_items WHERE item_id = p_item_id) THEN
        RAISE EXCEPTION 'Menu item % does not exist', p_item_id;
    END IF;
    IF EXISTS (SELECT 1 FROM order_items WHERE item_id = p_item_id) THEN
        UPDATE menu_items SET is_available = FALSE WHERE item_id = p_item_id;
        RAISE NOTICE 'Item % has sales history: marked unavailable instead of deleted', p_item_id;
    ELSE
        DELETE FROM menu_items WHERE item_id = p_item_id;
    END IF;
END $$;

CREATE PROCEDURE sp_create_addon(p_category_id INT, p_addon_name VARCHAR, p_price NUMERIC,
        p_ingredient_id INT, p_qty_used NUMERIC, p_user_id INT, INOUT p_addon_id INT DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_price IS NULL OR p_price < 0 THEN RAISE EXCEPTION 'Price must be zero or more'; END IF;
    IF p_ingredient_id IS NOT NULL AND COALESCE(p_qty_used, 0) <= 0 THEN
        RAISE EXCEPTION 'Quantity used must be greater than 0 when an ingredient is linked';
    END IF;
    INSERT INTO addons (category_id, addon_name, price, ingredient_id, qty_used)
    VALUES (p_category_id, trim(p_addon_name), p_price, p_ingredient_id, COALESCE(p_qty_used, 0))
    RETURNING addon_id INTO p_addon_id;
EXCEPTION
    WHEN unique_violation THEN RAISE EXCEPTION 'Add-on "%" already exists for this category', p_addon_name;
    WHEN foreign_key_violation THEN RAISE EXCEPTION 'Category or ingredient does not exist';
END $$;

CREATE PROCEDURE sp_update_addon(p_addon_id INT, p_price NUMERIC, p_is_available BOOLEAN, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_price IS NULL OR p_price < 0 THEN RAISE EXCEPTION 'Price must be zero or more'; END IF;
    UPDATE addons SET price = p_price, is_available = p_is_available WHERE addon_id = p_addon_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Add-on % does not exist', p_addon_id; END IF;
END $$;

CREATE PROCEDURE sp_set_recipe(p_item_id INT, p_ingredient_id INT, p_qty_used NUMERIC, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_qty_used IS NULL OR p_qty_used <= 0 THEN RAISE EXCEPTION 'Quantity used must be greater than 0'; END IF;
    INSERT INTO recipes (item_id, ingredient_id, qty_used) VALUES (p_item_id, p_ingredient_id, p_qty_used)
    ON CONFLICT (item_id, ingredient_id) DO UPDATE SET qty_used = EXCLUDED.qty_used;
EXCEPTION WHEN foreign_key_violation THEN
    RAISE EXCEPTION 'Menu item or ingredient does not exist';
END $$;

CREATE PROCEDURE sp_remove_recipe_line(p_item_id INT, p_ingredient_id INT, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    DELETE FROM recipes WHERE item_id = p_item_id AND ingredient_id = p_ingredient_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'That recipe line does not exist'; END IF;
END $$;

CREATE PROCEDURE sp_create_discount(p_user_id INT, p_name VARCHAR, p_type VARCHAR, p_value NUMERIC,
        INOUT p_discount_id INT DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF COALESCE(trim(p_name), '') = '' THEN RAISE EXCEPTION 'Discount name is required'; END IF;
    IF p_type NOT IN ('percent','fixed') THEN RAISE EXCEPTION 'Discount type must be percent or fixed'; END IF;
    IF p_value IS NULL OR p_value <= 0 THEN RAISE EXCEPTION 'Discount value must be greater than 0'; END IF;
    IF p_type = 'percent' AND p_value > 100 THEN RAISE EXCEPTION 'A percent discount cannot exceed 100'; END IF;
    INSERT INTO discounts (discount_name, discount_type, discount_value, created_by)
    VALUES (trim(p_name), p_type, p_value, p_user_id)
    RETURNING discount_id INTO p_discount_id;
END $$;

CREATE PROCEDURE sp_update_discount(p_discount_id INT, p_user_id INT, p_name VARCHAR, p_value NUMERIC, p_is_active BOOLEAN)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_value IS NULL OR p_value <= 0 THEN RAISE EXCEPTION 'Discount value must be greater than 0'; END IF;
    UPDATE discounts SET discount_name = trim(p_name), discount_value = p_value, is_active = p_is_active
     WHERE discount_id = p_discount_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Discount % does not exist', p_discount_id; END IF;
EXCEPTION WHEN check_violation THEN
    RAISE EXCEPTION 'Invalid discount value (a percent discount cannot exceed 100)';
END $$;

-- deletes the discount, or switches it off when orders already used it
CREATE PROCEDURE sp_delete_discount(p_discount_id INT, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF NOT EXISTS (SELECT 1 FROM discounts WHERE discount_id = p_discount_id) THEN
        RAISE EXCEPTION 'Discount % does not exist', p_discount_id;
    END IF;
    IF EXISTS (SELECT 1 FROM orders WHERE discount_id = p_discount_id) THEN
        UPDATE discounts SET is_active = FALSE WHERE discount_id = p_discount_id;
        RAISE NOTICE 'Discount % was used by orders: deactivated instead of deleted', p_discount_id;
    ELSE
        DELETE FROM discounts WHERE discount_id = p_discount_id;
    END IF;
END $$;

-- ---- inventory ----------------------------------------------------------
CREATE PROCEDURE sp_create_ingredient(p_name VARCHAR, p_unit VARCHAR, p_stock_qty NUMERIC,
        p_reorder_level NUMERIC, p_cost_per_unit NUMERIC, p_user_id INT, INOUT p_ingredient_id INT DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF COALESCE(trim(p_name), '') = '' OR COALESCE(trim(p_unit), '') = '' THEN
        RAISE EXCEPTION 'Ingredient name and unit are required';
    END IF;
    IF COALESCE(p_stock_qty, 0) < 0 OR COALESCE(p_reorder_level, 0) < 0 OR COALESCE(p_cost_per_unit, 0) < 0 THEN
        RAISE EXCEPTION 'Stock, reorder level and cost cannot be negative';
    END IF;
    INSERT INTO ingredients (ingredient_name, unit, stock_qty, reorder_level, cost_per_unit)
    VALUES (trim(p_name), trim(p_unit), COALESCE(p_stock_qty, 0), COALESCE(p_reorder_level, 0), COALESCE(p_cost_per_unit, 0))
    RETURNING ingredient_id INTO p_ingredient_id;
    IF COALESCE(p_stock_qty, 0) > 0 THEN
        INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity, unit_cost)
        VALUES (p_ingredient_id, p_user_id, 'stock_in', p_stock_qty, p_cost_per_unit);
    END IF;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'Ingredient "%" already exists', p_name;
END $$;

CREATE PROCEDURE sp_update_ingredient(p_ingredient_id INT, p_reorder_level NUMERIC, p_cost_per_unit NUMERIC, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_reorder_level < 0 OR p_cost_per_unit < 0 THEN RAISE EXCEPTION 'Values cannot be negative'; END IF;
    UPDATE ingredients SET reorder_level = p_reorder_level, cost_per_unit = p_cost_per_unit
     WHERE ingredient_id = p_ingredient_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ingredient % does not exist', p_ingredient_id; END IF;
END $$;

-- stock-in with quantity and cost per unit; the ingredient cost becomes a weighted average
CREATE PROCEDURE sp_stock_in(p_ingredient_id INT, p_quantity NUMERIC, p_unit_cost NUMERIC,
        p_supplier VARCHAR, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_stock NUMERIC; v_cost NUMERIC; v_base NUMERIC;
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_quantity IS NULL OR p_quantity <= 0 THEN RAISE EXCEPTION 'Stock-in quantity must be greater than 0'; END IF;
    IF p_unit_cost IS NULL OR p_unit_cost < 0 THEN RAISE EXCEPTION 'Cost per unit is required'; END IF;
    SELECT stock_qty, cost_per_unit INTO v_stock, v_cost FROM ingredients
     WHERE ingredient_id = p_ingredient_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ingredient % does not exist', p_ingredient_id; END IF;
    v_base := GREATEST(v_stock, 0);
    UPDATE ingredients
       SET stock_qty = stock_qty + p_quantity,
           cost_per_unit = ROUND((v_base * v_cost + p_quantity * p_unit_cost) / (v_base + p_quantity), 4)
     WHERE ingredient_id = p_ingredient_id;
    INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity, unit_cost, supplier)
    VALUES (p_ingredient_id, p_user_id, 'stock_in', p_quantity, p_unit_cost, NULLIF(trim(p_supplier), ''));
END $$;

-- lost or spoiled stock; the cause is required
CREATE PROCEDURE sp_record_waste(p_ingredient_id INT, p_quantity NUMERIC, p_cause VARCHAR, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_stock NUMERIC;
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_quantity IS NULL OR p_quantity <= 0 THEN RAISE EXCEPTION 'Waste quantity must be greater than 0'; END IF;
    IF COALESCE(trim(p_cause), '') = '' THEN RAISE EXCEPTION 'The cause of the loss is required'; END IF;
    SELECT stock_qty INTO v_stock FROM ingredients WHERE ingredient_id = p_ingredient_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ingredient % does not exist', p_ingredient_id; END IF;
    IF p_quantity > v_stock THEN RAISE EXCEPTION 'Cannot waste more than the stock on hand (%)', v_stock; END IF;
    UPDATE ingredients SET stock_qty = stock_qty - p_quantity WHERE ingredient_id = p_ingredient_id;
    INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity, cause)
    VALUES (p_ingredient_id, p_user_id, 'waste', -p_quantity, trim(p_cause));
END $$;

-- stock count: compares expected (system) with actual, then sets stock to the actual count
CREATE PROCEDURE sp_count_stock(p_ingredient_id INT, p_actual_qty NUMERIC, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_expected NUMERIC;
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_actual_qty IS NULL OR p_actual_qty < 0 THEN RAISE EXCEPTION 'Counted quantity cannot be negative'; END IF;
    SELECT stock_qty INTO v_expected FROM ingredients WHERE ingredient_id = p_ingredient_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ingredient % does not exist', p_ingredient_id; END IF;
    UPDATE ingredients SET stock_qty = p_actual_qty WHERE ingredient_id = p_ingredient_id;
    INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity, expected_qty, actual_qty)
    VALUES (p_ingredient_id, p_user_id, 'count', p_actual_qty - v_expected, v_expected, p_actual_qty);
END $$;

-- ---- expenses and users ---------------------------------------------------
CREATE PROCEDURE sp_create_expense(p_user_id INT, p_category VARCHAR, p_description VARCHAR, p_amount NUMERIC,
        p_expense_date DATE DEFAULT CURRENT_DATE, INOUT p_expense_id INT DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF COALESCE(trim(p_category), '') = '' THEN RAISE EXCEPTION 'Expense category is required'; END IF;
    IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'Amount must be greater than 0'; END IF;
    IF p_expense_date > CURRENT_DATE THEN RAISE EXCEPTION 'Expense date cannot be in the future'; END IF;
    INSERT INTO expenses (user_id, category, description, amount, expense_date)
    VALUES (p_user_id, trim(p_category), p_description, p_amount, COALESCE(p_expense_date, CURRENT_DATE))
    RETURNING expense_id INTO p_expense_id;
END $$;

CREATE PROCEDURE sp_delete_expense(p_expense_id INT, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    DELETE FROM expenses WHERE expense_id = p_expense_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Expense % does not exist', p_expense_id; END IF;
END $$;

CREATE PROCEDURE sp_create_user(p_admin_id INT, p_full_name VARCHAR, p_username VARCHAR, p_password TEXT,
        p_role VARCHAR, INOUT p_user_id INT DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_admin_id, ARRAY['owner']);
    IF p_role NOT IN ('owner','cashier','kitchen') THEN RAISE EXCEPTION 'Unknown role "%"', p_role; END IF;
    IF p_password IS NULL OR length(p_password) < 8 THEN RAISE EXCEPTION 'Password must be at least 8 characters'; END IF;
    INSERT INTO users (full_name, username, password_hash, role)
    VALUES (trim(p_full_name), lower(trim(p_username)), crypt(p_password, gen_salt('bf')), p_role)
    RETURNING user_id INTO p_user_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'Username "%" is already taken', p_username;
END $$;

CREATE PROCEDURE sp_deactivate_user(p_user_id INT, p_admin_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_admin_id, ARRAY['owner']);
    IF p_user_id = p_admin_id THEN RAISE EXCEPTION 'You cannot deactivate your own account'; END IF;
    UPDATE users SET is_active = FALSE WHERE user_id = p_user_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'User % does not exist', p_user_id; END IF;
END $$;

-- =====================================================================
-- 7. ROLES, GRANT AND REVOKE  (least privilege)
-- Nobody gets direct table access. Every role works only through
-- functions/procedures, which run as the table owner (SECURITY DEFINER).
-- =====================================================================
DO $$
DECLARE r TEXT;
BEGIN
    FOREACH r IN ARRAY ARRAY['nomi_owner','nomi_cashier','nomi_kitchen','nomi_auth'] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('CREATE ROLE %I NOLOGIN', r);
        END IF;
    END LOOP;
    -- demo login roles (CHANGE THE PASSWORDS before real use)
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'owner_user')   THEN CREATE ROLE owner_user   LOGIN PASSWORD 'owner_pw'   IN ROLE nomi_owner;   END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'cashier_user') THEN CREATE ROLE cashier_user LOGIN PASSWORD 'cashier_pw' IN ROLE nomi_cashier; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'kitchen_user') THEN CREATE ROLE kitchen_user LOGIN PASSWORD 'kitchen_pw' IN ROLE nomi_kitchen; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'auth_app')     THEN CREATE ROLE auth_app     LOGIN PASSWORD 'auth_pw'     IN ROLE nomi_auth;    END IF;
END $$;

-- the owner can do everything a cashier and kitchen staff can do
GRANT nomi_cashier, nomi_kitchen TO nomi_owner;

-- close everything first
REVOKE ALL ON ALL TABLES    IN SCHEMA public FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC;
REVOKE ALL ON ALL ROUTINES  IN SCHEMA public FROM PUBLIC;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
DO $$ BEGIN
    EXECUTE format('REVOKE ALL ON DATABASE %I FROM PUBLIC', current_database());
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO nomi_owner, nomi_cashier, nomi_kitchen, nomi_auth', current_database());
END $$;
GRANT USAGE ON SCHEMA public TO nomi_owner, nomi_cashier, nomi_kitchen, nomi_auth;

-- sign-in endpoint only
GRANT EXECUTE ON ROUTINE fn_login TO nomi_auth;

-- cashier / POS
GRANT EXECUTE ON ROUTINE fn_get_menu, fn_search_menu, fn_get_addons, fn_get_discounts, fn_preview_order,
      fn_calculate_order_total, fn_order_details, fn_order_summary, fn_search_orders, fn_kitchen_queue,
      fn_low_stock, fn_cash_expected,
      sp_create_order, sp_update_order_status, sp_void_order, sp_create_cash_report TO nomi_cashier;

-- kitchen
GRANT EXECUTE ON ROUTINE fn_kitchen_queue, fn_order_details, sp_update_order_status TO nomi_kitchen;

-- owner (plus everything cashier and kitchen have)
GRANT EXECUTE ON ROUTINE fn_sales_report, fn_sales_by_category, fn_sales_by_order_type, fn_sales_by_payment,
      fn_sales_by_hour, fn_best_sellers, fn_addon_sales, fn_voided_orders, fn_profit_report, fn_item_cost,
      fn_stock_count_variance, fn_cash_reports, fn_audit_report,
      sp_create_menu_item, sp_update_menu_item, sp_delete_menu_item,
      sp_create_addon, sp_update_addon, sp_set_recipe, sp_remove_recipe_line,
      sp_create_discount, sp_update_discount, sp_delete_discount,
      sp_create_ingredient, sp_update_ingredient, sp_stock_in, sp_record_waste, sp_count_stock,
      sp_create_expense, sp_delete_expense, sp_create_user, sp_deactivate_user TO nomi_owner;

-- NOT granted to anyone: fn_assert_role, fn_discount_amount, fn_order_ingredient_usage,
-- sp_add_order_items, all trigger functions, and every table (direct SELECT/INSERT/UPDATE/DELETE is denied).
