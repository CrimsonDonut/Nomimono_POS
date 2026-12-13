-- =====================================================================
-- NOMI v3 : PostgreSQL schema + database programmability + security
-- Matches the group's SAD paper (16 tables incl. promotions, store_settings,
-- confirmation fields on orders, payment status/provider_ref) and the
-- Database Administration rubric:
--   1 generate_series  -> see nomi_seed.sql
--   2 indexes          -> section 2
--   3 functions        -> section 5
--   4 procedures       -> section 6
--   5 roles/GRANT      -> section 7
--   6 triggers         -> section 4
--   7 HA               -> see nomi_ha_guide.md
-- Run as a superuser (e.g. postgres) on an empty database.
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;   -- password hashing (crypt / gen_salt)
CREATE EXTENSION IF NOT EXISTS pg_trgm;    -- fast ILIKE search on customer names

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
    is_active      BOOLEAN NOT NULL DEFAULT TRUE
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

-- add-ons are offered per category; ingredient is optional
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

CREATE TABLE promotions (
    promo_id       SERIAL PRIMARY KEY,
    title          VARCHAR(100) NOT NULL,
    description    VARCHAR(200),
    discount_type  VARCHAR(10) NOT NULL CHECK (discount_type IN ('percent','fixed')),
    discount_value NUMERIC(10,2) NOT NULL CHECK (discount_value >= 0),
    start_date     DATE NOT NULL,
    end_date       DATE NOT NULL,
    is_active      BOOLEAN NOT NULL DEFAULT TRUE,
    created_by     INT NOT NULL REFERENCES users(user_id),
    CHECK (end_date >= start_date)
);

-- exactly one row (the single cafe)
CREATE TABLE store_settings (
    store_id       INT PRIMARY KEY DEFAULT 1 CHECK (store_id = 1),
    hours          TEXT NOT NULL,
    address        VARCHAR(200) NOT NULL,
    map_link       VARCHAR(200),
    updated_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_by     INT REFERENCES users(user_id)
);

CREATE TABLE orders (
    order_id             SERIAL PRIMARY KEY,
    client_uuid          UUID NOT NULL UNIQUE,           -- created on the device (offline sync)
    user_id              INT REFERENCES users(user_id),  -- cashier; NULL for online orders
    order_type           VARCHAR(10) NOT NULL CHECK (order_type IN ('dine_in','takeout','pickup')),
                                                         -- pickup = advance online order
    customer_name        VARCHAR(100),
    customer_contact     VARCHAR(20),
    pickup_time          TIMESTAMPTZ,
    status               VARCHAR(10) NOT NULL DEFAULT 'pending'
                         CHECK (status IN ('pending','preparing','ready','completed','cancelled')),
    is_confirmed         BOOLEAN NOT NULL DEFAULT FALSE, -- cashier confirmed; triggers stock deduction
    confirmed_by_user_id INT REFERENCES users(user_id),
    confirmed_at         TIMESTAMPTZ,
    discount_amount      NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
    total_amount         NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (total_amount >= 0),
    created_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    synced_at            TIMESTAMPTZ,
    CONSTRAINT chk_pickup_details CHECK (order_type <> 'pickup'
        OR (customer_name IS NOT NULL AND customer_contact IS NOT NULL AND pickup_time IS NOT NULL))
);

-- line_total = quantity * (unit_price + sum of this line's add-ons)  (kept by trigger)
CREATE TABLE order_items (
    order_item_id  SERIAL PRIMARY KEY,
    order_id       INT NOT NULL REFERENCES orders(order_id) ON DELETE CASCADE,
    item_id        INT NOT NULL REFERENCES menu_items(item_id),
    quantity       INT NOT NULL CHECK (quantity > 0),
    unit_price     NUMERIC(10,2) NOT NULL,
    notes          VARCHAR(200),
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

CREATE TABLE payments (
    payment_id     SERIAL PRIMARY KEY,
    order_id       INT NOT NULL REFERENCES orders(order_id),
    method         VARCHAR(10) NOT NULL CHECK (method IN ('cash','gcash','maya','card')),
    amount_paid    NUMERIC(10,2) NOT NULL CHECK (amount_paid >= 0),
    change_given   NUMERIC(10,2) NOT NULL DEFAULT 0,
    status         VARCHAR(10) NOT NULL DEFAULT 'paid'
                   CHECK (status IN ('pending','paid','failed','refunded')),
    provider_ref   VARCHAR(100),                        -- e-wallet / card provider reference
    paid_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE inventory_logs (
    log_id         SERIAL PRIMARY KEY,
    ingredient_id  INT NOT NULL REFERENCES ingredients(ingredient_id),
    user_id        INT REFERENCES users(user_id),       -- NULL = system action
    order_id       INT REFERENCES orders(order_id),
    log_type       VARCHAR(10) NOT NULL CHECK (log_type IN ('restock','usage','waste','adjust')),
    quantity       NUMERIC(12,3) NOT NULL,              -- + added, - removed
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE expenses (
    expense_id     SERIAL PRIMARY KEY,
    user_id        INT NOT NULL REFERENCES users(user_id),
    category       VARCHAR(30) NOT NULL,
    description    VARCHAR(200),
    amount         NUMERIC(10,2) NOT NULL CHECK (amount >= 0),
    expense_date   DATE NOT NULL DEFAULT CURRENT_DATE
);

-- NEW in v3: filled automatically by triggers
CREATE TABLE audit_logs (
    audit_id       BIGSERIAL PRIMARY KEY,
    table_name     VARCHAR(50) NOT NULL,
    record_id      VARCHAR(50),
    action         VARCHAR(12) NOT NULL CHECK (action IN ('INSERT','UPDATE','DELETE','LOW_STOCK')),
    old_data       JSONB,
    new_data       JSONB,
    changed_by     INT,                                  -- NOMI user (set by procedures)
    db_user        TEXT NOT NULL DEFAULT session_user,   -- PostgreSQL login
    changed_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- =====================================================================
-- 2. INDEXES  (foreign keys are not indexed automatically in PostgreSQL)
-- =====================================================================
-- sales reports: only completed orders, index-only scan on date + total
CREATE INDEX idx_orders_completed_date ON orders (created_at) INCLUDE (total_amount)
    WHERE status = 'completed';
-- kitchen queue / pending online orders: tiny partial index, stays fast at 1M+ rows
CREATE INDEX idx_orders_active_queue   ON orders (created_at)
    WHERE status IN ('pending','preparing','ready');
CREATE INDEX idx_orders_user           ON orders (user_id);
CREATE INDEX idx_orders_customer_trgm  ON orders USING gin (customer_name gin_trgm_ops);

CREATE INDEX idx_order_items_order     ON order_items (order_id) INCLUDE (item_id, quantity, line_total);
CREATE INDEX idx_order_items_item      ON order_items (item_id);
CREATE INDEX idx_oia_addon             ON order_item_addons (addon_id);
CREATE INDEX idx_payments_order        ON payments (order_id);
CREATE INDEX idx_menu_category         ON menu_items (category_id);
CREATE INDEX idx_recipes_ingredient    ON recipes (ingredient_id);
CREATE INDEX idx_invlog_ingredient     ON inventory_logs (ingredient_id, created_at DESC);
CREATE INDEX idx_invlog_order          ON inventory_logs (order_id) WHERE order_id IS NOT NULL;
CREATE INDEX idx_expenses_date         ON expenses (expense_date);
CREATE INDEX idx_audit_record          ON audit_logs (table_name, record_id);
CREATE INDEX idx_audit_date            ON audit_logs (changed_at);

-- =====================================================================
-- 3. INTERNAL HELPERS (not granted to any application role)
-- =====================================================================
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
    PERFORM set_config('nomi.user_id', p_user_id::TEXT, true);   -- used by audit trigger
END $$;

-- =====================================================================
-- 4. TRIGGERS
-- =====================================================================
-- 4.1 AUDIT LOGGING (generic)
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

CREATE TRIGGER trg_audit_users      AFTER INSERT OR UPDATE OR DELETE ON users
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('user_id');
CREATE TRIGGER trg_audit_menu       AFTER INSERT OR UPDATE OR DELETE ON menu_items
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('item_id');
CREATE TRIGGER trg_audit_addons     AFTER INSERT OR UPDATE OR DELETE ON addons
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('addon_id');
CREATE TRIGGER trg_audit_promos     AFTER INSERT OR UPDATE OR DELETE ON promotions
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('promo_id');
CREATE TRIGGER trg_audit_settings   AFTER INSERT OR UPDATE OR DELETE ON store_settings
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('store_id');
CREATE TRIGGER trg_audit_expenses   AFTER INSERT OR UPDATE OR DELETE ON expenses
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('expense_id');
CREATE TRIGGER trg_audit_payments   AFTER INSERT OR UPDATE OR DELETE ON payments
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('payment_id');
CREATE TRIGGER trg_audit_ingr_ins   AFTER INSERT OR DELETE ON ingredients
    FOR EACH ROW EXECUTE FUNCTION fn_trg_audit('ingredient_id');
-- stock changes are already tracked by inventory_logs; audit only definition changes
CREATE TRIGGER trg_audit_ingr_upd   AFTER UPDATE ON ingredients
    FOR EACH ROW WHEN (OLD.ingredient_name IS DISTINCT FROM NEW.ingredient_name
                    OR OLD.reorder_level   IS DISTINCT FROM NEW.reorder_level
                    OR OLD.cost_per_unit   IS DISTINCT FROM NEW.cost_per_unit)
    EXECUTE FUNCTION fn_trg_audit('ingredient_id');
CREATE TRIGGER trg_audit_orders     AFTER UPDATE ON orders
    FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status
                    OR OLD.is_confirmed IS DISTINCT FROM NEW.is_confirmed)
    EXECUTE FUNCTION fn_trg_audit('order_id');

-- 4.2 AUTOMATIC CALCULATIONS: line totals and order total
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
BEGIN
    UPDATE orders o
       SET total_amount = GREATEST(COALESCE(
             (SELECT SUM(oi.line_total) FROM order_items oi WHERE oi.order_id = o.order_id), 0)
             - o.discount_amount, 0)
     WHERE o.order_id = COALESCE(NEW.order_id, OLD.order_id);
    RETURN NULL;
END $$;
CREATE TRIGGER trg_order_total AFTER INSERT OR UPDATE OR DELETE ON order_items
    FOR EACH ROW EXECUTE FUNCTION fn_trg_order_total();

-- 4.3 DATA VALIDATION: allowed order status flow
CREATE FUNCTION fn_trg_status_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.status IN ('completed','cancelled') THEN
        RAISE EXCEPTION 'Order % is already % and cannot change status', OLD.order_id, OLD.status;
    END IF;
    IF NEW.status <> 'cancelled' AND NOT NEW.is_confirmed THEN
        RAISE EXCEPTION 'Order % must be confirmed by the cashier first', OLD.order_id;
    END IF;
    IF (OLD.status, NEW.status) NOT IN (('pending','preparing'), ('preparing','ready'),
        ('ready','completed'), ('pending','cancelled'), ('preparing','cancelled')) THEN
        RAISE EXCEPTION 'Invalid status change: % -> %', OLD.status, NEW.status;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_status_guard BEFORE UPDATE OF status ON orders
    FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
    EXECUTE FUNCTION fn_trg_status_guard();

-- 4.4 INVENTORY ADJUSTMENT: deduct ingredients when an order is confirmed
CREATE FUNCTION fn_trg_deduct_stock() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    WITH upd AS (
        UPDATE ingredients i SET stock_qty = i.stock_qty - u.used
          FROM fn_order_ingredient_usage(NEW.order_id) u
         WHERE i.ingredient_id = u.ingredient_id
        RETURNING i.ingredient_id, u.used
    )
    INSERT INTO inventory_logs (ingredient_id, user_id, order_id, log_type, quantity)
    SELECT upd.ingredient_id, NEW.confirmed_by_user_id, NEW.order_id, 'usage', -upd.used FROM upd;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_deduct_stock AFTER UPDATE OF is_confirmed ON orders
    FOR EACH ROW WHEN (NEW.is_confirmed AND NOT OLD.is_confirmed)
    EXECUTE FUNCTION fn_trg_deduct_stock();

-- 4.5 INVENTORY ADJUSTMENT: put ingredients back when a confirmed order is cancelled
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
    SELECT upd.ingredient_id, NULLIF(current_setting('nomi.user_id', true), '')::INT,
           NEW.order_id, 'adjust', upd.used FROM upd;
    RETURN NEW;
END $$;
CREATE TRIGGER trg_restore_stock AFTER UPDATE OF status ON orders
    FOR EACH ROW WHEN (NEW.status = 'cancelled' AND OLD.status <> 'cancelled' AND OLD.is_confirmed)
    EXECUTE FUNCTION fn_trg_restore_stock();

-- 4.6 TRANSACTION MONITORING: low-stock alert (feeds the owner's alert)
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

-- =====================================================================
-- 5. FUNCTIONS FOR DATA RETRIEVAL
-- =====================================================================
CREATE FUNCTION fn_login(p_username VARCHAR, p_password TEXT)
RETURNS TABLE (user_id INT, full_name VARCHAR, role VARCHAR)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT u.user_id, u.full_name, u.role FROM users u
    WHERE u.username = p_username AND u.is_active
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

CREATE FUNCTION fn_get_store_info()
RETURNS TABLE (hours TEXT, address VARCHAR, map_link VARCHAR)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT s.hours, s.address, s.map_link FROM store_settings s WHERE s.store_id = 1;
$$;

CREATE FUNCTION fn_active_promotions()
RETURNS TABLE (promo_id INT, title VARCHAR, description VARCHAR, discount_type VARCHAR,
               discount_value NUMERIC, end_date DATE)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT p.promo_id, p.title, p.description, p.discount_type, p.discount_value, p.end_date
    FROM promotions p
    WHERE p.is_active AND CURRENT_DATE BETWEEN p.start_date AND p.end_date
    ORDER BY p.end_date;
$$;

CREATE FUNCTION fn_calculate_order_total(p_order_id INT)
RETURNS NUMERIC
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT GREATEST(
        COALESCE(SUM(oi.quantity * (oi.unit_price + COALESCE(
            (SELECT SUM(a.unit_price * a.quantity) FROM order_item_addons a
              WHERE a.order_item_id = oi.order_item_id), 0))), 0)
        - COALESCE((SELECT o.discount_amount FROM orders o WHERE o.order_id = p_order_id), 0), 0)
    FROM order_items oi WHERE oi.order_id = p_order_id;
$$;

CREATE FUNCTION fn_order_details(p_order_id INT)
RETURNS TABLE (order_item_id INT, item_name VARCHAR, quantity INT, unit_price NUMERIC,
               addon_list TEXT, notes VARCHAR, line_total NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT oi.order_item_id, m.item_name, oi.quantity, oi.unit_price,
           (SELECT string_agg(a.addon_name || CASE WHEN x.quantity > 1 THEN ' x' || x.quantity ELSE '' END,
                              ', ' ORDER BY a.addon_name)
              FROM order_item_addons x JOIN addons a ON a.addon_id = x.addon_id
             WHERE x.order_item_id = oi.order_item_id),
           oi.notes, oi.line_total
    FROM order_items oi JOIN menu_items m ON m.item_id = oi.item_id
    WHERE oi.order_id = p_order_id
    ORDER BY oi.order_item_id;
$$;

CREATE FUNCTION fn_check_order_status(p_order_id INT, p_contact VARCHAR)
RETURNS TABLE (order_id INT, status VARCHAR, is_confirmed BOOLEAN, pickup_time TIMESTAMPTZ, total_amount NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.order_id, o.status, o.is_confirmed, o.pickup_time, o.total_amount
    FROM orders o WHERE o.order_id = p_order_id AND o.customer_contact = p_contact;
$$;

CREATE FUNCTION fn_kitchen_queue()
RETURNS TABLE (order_id INT, order_type VARCHAR, customer_name VARCHAR, pickup_time TIMESTAMPTZ,
               status VARCHAR, created_at TIMESTAMPTZ, items TEXT)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.order_id, o.order_type, o.customer_name, o.pickup_time, o.status, o.created_at,
           (SELECT string_agg(oi.quantity || 'x ' || m.item_name, ', ' ORDER BY oi.order_item_id)
              FROM order_items oi JOIN menu_items m ON m.item_id = oi.item_id
             WHERE oi.order_id = o.order_id)
    FROM orders o
    WHERE o.is_confirmed AND o.status IN ('pending','preparing','ready')
    ORDER BY COALESCE(o.pickup_time, o.created_at);
$$;

CREATE FUNCTION fn_pending_online_orders()
RETURNS TABLE (order_id INT, customer_name VARCHAR, customer_contact VARCHAR, pickup_time TIMESTAMPTZ,
               total_amount NUMERIC, is_paid BOOLEAN)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.order_id, o.customer_name, o.customer_contact, o.pickup_time, o.total_amount,
           EXISTS (SELECT 1 FROM payments p WHERE p.order_id = o.order_id AND p.status = 'paid')
    FROM orders o
    WHERE o.order_type = 'pickup' AND NOT o.is_confirmed AND o.status = 'pending'
    ORDER BY o.created_at;
$$;

CREATE FUNCTION fn_search_orders(p_customer VARCHAR DEFAULT NULL, p_status VARCHAR DEFAULT NULL,
                                 p_from DATE DEFAULT NULL, p_to DATE DEFAULT NULL, p_limit INT DEFAULT 50)
RETURNS TABLE (order_id INT, order_type VARCHAR, customer_name VARCHAR, status VARCHAR,
               total_amount NUMERIC, created_at TIMESTAMPTZ)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.order_id, o.order_type, o.customer_name, o.status, o.total_amount, o.created_at
    FROM orders o
    WHERE (p_customer IS NULL OR o.customer_name ILIKE '%' || p_customer || '%')
      AND (p_status   IS NULL OR o.status = p_status)
      AND (p_from     IS NULL OR o.created_at >= p_from)
      AND (p_to       IS NULL OR o.created_at <  p_to + 1)
    ORDER BY o.created_at DESC
    LIMIT p_limit;
$$;

CREATE FUNCTION fn_sales_report(p_from DATE, p_to DATE)
RETURNS TABLE (sales_date DATE, total_orders BIGINT, total_sales NUMERIC, avg_order NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.created_at::date, COUNT(*), SUM(o.total_amount), ROUND(AVG(o.total_amount), 2)
    FROM orders o
    WHERE o.status = 'completed' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY o.created_at::date
    ORDER BY 1;
$$;

CREATE FUNCTION fn_best_sellers(p_from DATE, p_to DATE, p_limit INT DEFAULT 10)
RETURNS TABLE (item_name VARCHAR, units_sold BIGINT, revenue NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT m.item_name, SUM(oi.quantity), SUM(oi.line_total)
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    JOIN menu_items m   ON m.item_id = oi.item_id
    WHERE o.status = 'completed' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY m.item_name
    ORDER BY 2 DESC
    LIMIT p_limit;
$$;

CREATE FUNCTION fn_addon_sales(p_from DATE, p_to DATE)
RETURNS TABLE (addon_name VARCHAR, times_ordered BIGINT, addon_revenue NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT a.addon_name, SUM(x.quantity * oi.quantity), SUM(x.unit_price * x.quantity * oi.quantity)
    FROM orders o
    JOIN order_items oi        ON oi.order_id = o.order_id
    JOIN order_item_addons x   ON x.order_item_id = oi.order_item_id
    JOIN addons a              ON a.addon_id = x.addon_id
    WHERE o.status = 'completed' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY a.addon_name
    ORDER BY 3 DESC;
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

-- sales, food cost (items + add-ons, at current ingredient cost), expenses, net profit
CREATE FUNCTION fn_profit_report(p_from DATE, p_to DATE)
RETURNS TABLE (total_sales NUMERIC, food_cost NUMERIC, gross_profit NUMERIC,
               total_expenses NUMERIC, net_profit NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    WITH s AS (
        SELECT COALESCE(SUM(o.total_amount), 0) AS v FROM orders o
        WHERE o.status = 'completed' AND o.created_at >= p_from AND o.created_at < p_to + 1
    ), c AS (
        SELECT COALESCE(SUM(x.cost), 0) AS v FROM (
            SELECT r.qty_used * i.cost_per_unit * oi.quantity AS cost
            FROM orders o
            JOIN order_items oi ON oi.order_id = o.order_id
            JOIN recipes r      ON r.item_id = oi.item_id
            JOIN ingredients i  ON i.ingredient_id = r.ingredient_id
            WHERE o.status = 'completed' AND o.created_at >= p_from AND o.created_at < p_to + 1
            UNION ALL
            SELECT a.qty_used * i.cost_per_unit * oia.quantity * oi.quantity
            FROM orders o
            JOIN order_items oi       ON oi.order_id = o.order_id
            JOIN order_item_addons oia ON oia.order_item_id = oi.order_item_id
            JOIN addons a             ON a.addon_id = oia.addon_id
            JOIN ingredients i        ON i.ingredient_id = a.ingredient_id
            WHERE o.status = 'completed' AND o.created_at >= p_from AND o.created_at < p_to + 1
        ) x
    ), e AS (
        SELECT COALESCE(SUM(ex.amount), 0) AS v FROM expenses ex
        WHERE ex.expense_date BETWEEN p_from AND p_to
    )
    SELECT s.v, c.v, s.v - c.v, e.v, s.v - c.v - e.v FROM s, c, e;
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
-- Every procedure: validates input, raises clear exceptions, runs as one
-- transaction (any error rolls the whole CALL back).
-- =====================================================================

-- ---- orders -----------------------------------------------------------
-- internal: adds items (+ add-ons) from JSON to an order
-- p_items = [{"item_id":1,"quantity":2,"notes":"less sugar","addons":[{"addon_id":1,"quantity":1}]}]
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

        INSERT INTO order_items (order_id, item_id, quantity, unit_price, notes)
        VALUES (p_order_id, v_menu.item_id, v_qty, v_menu.price, NULLIF(v_item ->> 'notes', ''))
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

-- cashier: walk-in order (dine_in / takeout). Safe to call twice with the same
-- client_uuid (offline sync): the existing order id is returned.
CREATE PROCEDURE sp_create_order(p_user_id INT, p_order_type VARCHAR, p_customer_name VARCHAR,
        p_customer_contact VARCHAR, p_discount_amount NUMERIC, p_items JSONB,
        p_client_uuid UUID DEFAULT NULL, p_created_at TIMESTAMPTZ DEFAULT NULL,
        INOUT p_order_id INT DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_uuid UUID := COALESCE(p_client_uuid, gen_random_uuid());
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['cashier','owner']);
    IF p_order_type NOT IN ('dine_in','takeout') THEN
        RAISE EXCEPTION 'Walk-in orders must be dine_in or takeout (got %)', p_order_type;
    END IF;
    IF COALESCE(p_discount_amount, 0) < 0 THEN RAISE EXCEPTION 'Discount cannot be negative'; END IF;

    SELECT o.order_id INTO p_order_id FROM orders o WHERE o.client_uuid = v_uuid;
    IF FOUND THEN RETURN; END IF;                       -- already synced

    INSERT INTO orders (client_uuid, user_id, order_type, customer_name, customer_contact,
                        discount_amount, created_at, synced_at)
    VALUES (v_uuid, p_user_id, p_order_type, p_customer_name, p_customer_contact,
            COALESCE(p_discount_amount, 0), COALESCE(p_created_at, now()), now())
    RETURNING order_id INTO p_order_id;

    CALL sp_add_order_items(p_order_id, p_items);

    -- cashier entered it, so it is confirmed -> trigger deducts ingredients
    UPDATE orders SET is_confirmed = TRUE, confirmed_by_user_id = p_user_id, confirmed_at = now()
     WHERE order_id = p_order_id;
END $$;

-- website: advance pickup order (unconfirmed until paid and confirmed by the cashier)
CREATE PROCEDURE sp_create_pickup_order(p_customer_name VARCHAR, p_customer_contact VARCHAR,
        p_pickup_time TIMESTAMPTZ, p_items JSONB, INOUT p_order_id INT DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF COALESCE(trim(p_customer_name), '') = '' OR COALESCE(trim(p_customer_contact), '') = '' THEN
        RAISE EXCEPTION 'Customer name and contact number are required';
    END IF;
    IF p_pickup_time IS NULL OR p_pickup_time < now() THEN
        RAISE EXCEPTION 'Pickup time must be in the future';
    END IF;
    INSERT INTO orders (client_uuid, order_type, customer_name, customer_contact, pickup_time, synced_at)
    VALUES (gen_random_uuid(), 'pickup', trim(p_customer_name), trim(p_customer_contact), p_pickup_time, now())
    RETURNING order_id INTO p_order_id;
    CALL sp_add_order_items(p_order_id, p_items);
END $$;

-- website: online payment result (verified by the app server with the provider)
CREATE PROCEDURE sp_record_online_payment(p_order_id INT, p_method VARCHAR, p_provider_ref VARCHAR)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_order orders%ROWTYPE;
BEGIN
    IF p_method NOT IN ('gcash','maya','card') THEN RAISE EXCEPTION 'Online payment must be gcash, maya or card'; END IF;
    IF COALESCE(trim(p_provider_ref), '') = '' THEN RAISE EXCEPTION 'Provider reference is required'; END IF;
    SELECT * INTO v_order FROM orders WHERE order_id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Order % does not exist', p_order_id; END IF;
    IF v_order.order_type <> 'pickup' OR v_order.status <> 'pending' OR v_order.is_confirmed THEN
        RAISE EXCEPTION 'Order % cannot accept an online payment', p_order_id;
    END IF;
    IF EXISTS (SELECT 1 FROM payments WHERE order_id = p_order_id AND status = 'paid') THEN
        RAISE EXCEPTION 'Order % is already paid', p_order_id;
    END IF;
    INSERT INTO payments (order_id, method, amount_paid, change_given, status, provider_ref)
    VALUES (p_order_id, p_method, v_order.total_amount, 0, 'paid', trim(p_provider_ref));
END $$;

-- cashier: counter payment; returns the change
CREATE PROCEDURE sp_record_payment(p_order_id INT, p_user_id INT, p_method VARCHAR, p_amount_paid NUMERIC,
        p_provider_ref VARCHAR DEFAULT NULL, INOUT p_change NUMERIC DEFAULT 0)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_order orders%ROWTYPE;
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['cashier','owner']);
    SELECT * INTO v_order FROM orders WHERE order_id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Order % does not exist', p_order_id; END IF;
    IF v_order.status = 'cancelled' THEN RAISE EXCEPTION 'Order % is cancelled', p_order_id; END IF;
    IF EXISTS (SELECT 1 FROM payments WHERE order_id = p_order_id AND status = 'paid') THEN
        RAISE EXCEPTION 'Order % is already paid', p_order_id;
    END IF;
    IF p_method <> 'cash' AND COALESCE(trim(p_provider_ref), '') = '' THEN
        RAISE EXCEPTION 'Reference number is required for % payments', p_method;
    END IF;
    IF p_amount_paid IS NULL OR p_amount_paid < v_order.total_amount THEN
        RAISE EXCEPTION 'Amount paid (%) is less than the total (%)', p_amount_paid, v_order.total_amount;
    END IF;
    p_change := CASE WHEN p_method = 'cash' THEN p_amount_paid - v_order.total_amount ELSE 0 END;
    INSERT INTO payments (order_id, method, amount_paid, change_given, status, provider_ref)
    VALUES (p_order_id, p_method, p_amount_paid, p_change, 'paid', p_provider_ref);
END $$;

-- cashier: review and confirm a paid online order (trigger deducts ingredients)
CREATE PROCEDURE sp_confirm_online_order(p_order_id INT, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_order orders%ROWTYPE;
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['cashier','owner']);
    SELECT * INTO v_order FROM orders WHERE order_id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Order % does not exist', p_order_id; END IF;
    IF v_order.order_type <> 'pickup' OR v_order.is_confirmed OR v_order.status <> 'pending' THEN
        RAISE EXCEPTION 'Order % is not a pending online order', p_order_id;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM payments WHERE order_id = p_order_id AND status = 'paid') THEN
        RAISE EXCEPTION 'Order % has no successful payment yet', p_order_id;
    END IF;
    UPDATE orders SET is_confirmed = TRUE, confirmed_by_user_id = p_user_id, confirmed_at = now()
     WHERE order_id = p_order_id;
END $$;

-- kitchen / cashier / owner: move an order along (pending > preparing > ready > completed)
CREATE PROCEDURE sp_update_order_status(p_order_id INT, p_new_status VARCHAR, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['kitchen','cashier','owner']);
    IF p_new_status NOT IN ('preparing','ready','completed') THEN
        RAISE EXCEPTION 'Status must be preparing, ready or completed (use sp_cancel_order to cancel)';
    END IF;
    UPDATE orders SET status = p_new_status WHERE order_id = p_order_id;   -- guarded by trigger
    IF NOT FOUND THEN RAISE EXCEPTION 'Order % does not exist', p_order_id; END IF;
END $$;

-- cashier: cancel (restores ingredients via trigger, refunds payments)
CREATE PROCEDURE sp_cancel_order(p_order_id INT, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['cashier','owner']);
    UPDATE orders SET status = 'cancelled' WHERE order_id = p_order_id;    -- guarded by trigger
    IF NOT FOUND THEN RAISE EXCEPTION 'Order % does not exist', p_order_id; END IF;
    UPDATE payments SET status = 'refunded' WHERE order_id = p_order_id AND status = 'paid';
END $$;

-- scheduled job: cancel online orders that were never paid
CREATE PROCEDURE sp_expire_unpaid_orders(p_minutes INT DEFAULT 30)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_count INT;
BEGIN
    UPDATE orders o SET status = 'cancelled'
     WHERE o.order_type = 'pickup' AND NOT o.is_confirmed AND o.status = 'pending'
       AND o.created_at < now() - make_interval(mins => p_minutes)
       AND NOT EXISTS (SELECT 1 FROM payments p WHERE p.order_id = o.order_id AND p.status = 'paid');
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RAISE NOTICE '% unpaid online order(s) cancelled', v_count;
END $$;

-- ---- menu, add-ons, recipes ------------------------------------------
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

-- ---- inventory ---------------------------------------------------------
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
        INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity)
        VALUES (p_ingredient_id, p_user_id, 'restock', p_stock_qty);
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

CREATE PROCEDURE sp_restock_ingredient(p_ingredient_id INT, p_quantity NUMERIC, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_quantity IS NULL OR p_quantity <= 0 THEN RAISE EXCEPTION 'Restock quantity must be greater than 0'; END IF;
    UPDATE ingredients SET stock_qty = stock_qty + p_quantity WHERE ingredient_id = p_ingredient_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ingredient % does not exist', p_ingredient_id; END IF;
    INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity)
    VALUES (p_ingredient_id, p_user_id, 'restock', p_quantity);
END $$;

CREATE PROCEDURE sp_record_waste(p_ingredient_id INT, p_quantity NUMERIC, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_stock NUMERIC;
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner','kitchen']);
    IF p_quantity IS NULL OR p_quantity <= 0 THEN RAISE EXCEPTION 'Waste quantity must be greater than 0'; END IF;
    SELECT stock_qty INTO v_stock FROM ingredients WHERE ingredient_id = p_ingredient_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ingredient % does not exist', p_ingredient_id; END IF;
    IF p_quantity > v_stock THEN RAISE EXCEPTION 'Cannot waste more than the stock on hand (%)', v_stock; END IF;
    UPDATE ingredients SET stock_qty = stock_qty - p_quantity WHERE ingredient_id = p_ingredient_id;
    INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity)
    VALUES (p_ingredient_id, p_user_id, 'waste', -p_quantity);
END $$;

-- physical count: sets stock to the counted value and logs the difference
CREATE PROCEDURE sp_adjust_stock(p_ingredient_id INT, p_counted_qty NUMERIC, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_old NUMERIC;
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_counted_qty IS NULL OR p_counted_qty < 0 THEN RAISE EXCEPTION 'Counted quantity cannot be negative'; END IF;
    SELECT stock_qty INTO v_old FROM ingredients WHERE ingredient_id = p_ingredient_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ingredient % does not exist', p_ingredient_id; END IF;
    UPDATE ingredients SET stock_qty = p_counted_qty WHERE ingredient_id = p_ingredient_id;
    INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity)
    VALUES (p_ingredient_id, p_user_id, 'adjust', p_counted_qty - v_old);
END $$;

-- ---- expenses, promotions, store settings, users ------------------------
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

CREATE PROCEDURE sp_create_promotion(p_user_id INT, p_title VARCHAR, p_description VARCHAR, p_discount_type VARCHAR,
        p_discount_value NUMERIC, p_start_date DATE, p_end_date DATE, INOUT p_promo_id INT DEFAULT NULL)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_discount_type NOT IN ('percent','fixed') THEN RAISE EXCEPTION 'Discount type must be percent or fixed'; END IF;
    IF p_discount_value IS NULL OR p_discount_value <= 0 THEN RAISE EXCEPTION 'Discount value must be greater than 0'; END IF;
    IF p_discount_type = 'percent' AND p_discount_value > 100 THEN RAISE EXCEPTION 'Percent discount cannot exceed 100'; END IF;
    IF p_end_date < p_start_date THEN RAISE EXCEPTION 'End date cannot be before start date'; END IF;
    INSERT INTO promotions (title, description, discount_type, discount_value, start_date, end_date, created_by)
    VALUES (trim(p_title), p_description, p_discount_type, p_discount_value, p_start_date, p_end_date, p_user_id)
    RETURNING promo_id INTO p_promo_id;
END $$;

CREATE PROCEDURE sp_update_promotion(p_promo_id INT, p_user_id INT, p_title VARCHAR, p_description VARCHAR,
        p_discount_value NUMERIC, p_end_date DATE, p_is_active BOOLEAN)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_discount_value <= 0 THEN RAISE EXCEPTION 'Discount value must be greater than 0'; END IF;
    UPDATE promotions SET title = trim(p_title), description = p_description,
           discount_value = p_discount_value, end_date = p_end_date, is_active = p_is_active
     WHERE promo_id = p_promo_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Promotion % does not exist', p_promo_id; END IF;
EXCEPTION WHEN check_violation THEN
    RAISE EXCEPTION 'Promotion values are invalid (check dates and discount)';
END $$;

CREATE PROCEDURE sp_delete_promotion(p_promo_id INT, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    DELETE FROM promotions WHERE promo_id = p_promo_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Promotion % does not exist', p_promo_id; END IF;
END $$;

CREATE PROCEDURE sp_update_store_settings(p_hours TEXT, p_address VARCHAR, p_map_link VARCHAR, p_user_id INT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF COALESCE(trim(p_hours), '') = '' OR COALESCE(trim(p_address), '') = '' THEN
        RAISE EXCEPTION 'Hours and address are required';
    END IF;
    INSERT INTO store_settings (store_id, hours, address, map_link, updated_at, updated_by)
    VALUES (1, p_hours, p_address, p_map_link, now(), p_user_id)
    ON CONFLICT (store_id) DO UPDATE
       SET hours = EXCLUDED.hours, address = EXCLUDED.address, map_link = EXCLUDED.map_link,
           updated_at = now(), updated_by = EXCLUDED.updated_by;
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
    FOREACH r IN ARRAY ARRAY['nomi_owner','nomi_cashier','nomi_kitchen','nomi_web','nomi_auth'] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('CREATE ROLE %I NOLOGIN', r);
        END IF;
    END LOOP;
    -- demo login roles (CHANGE THE PASSWORDS before real use)
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'owner_user')   THEN CREATE ROLE owner_user   LOGIN PASSWORD 'owner_pw'   IN ROLE nomi_owner;   END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'cashier_user') THEN CREATE ROLE cashier_user LOGIN PASSWORD 'cashier_pw' IN ROLE nomi_cashier; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'kitchen_user') THEN CREATE ROLE kitchen_user LOGIN PASSWORD 'kitchen_pw' IN ROLE nomi_kitchen; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'web_app')      THEN CREATE ROLE web_app      LOGIN PASSWORD 'web_pw'      IN ROLE nomi_web;     END IF;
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
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO nomi_owner, nomi_cashier, nomi_kitchen, nomi_web, nomi_auth', current_database());
END $$;
GRANT USAGE ON SCHEMA public TO nomi_owner, nomi_cashier, nomi_kitchen, nomi_web, nomi_auth;

-- login (used by the app's sign-in endpoint only)
GRANT EXECUTE ON ROUTINE fn_login TO nomi_auth;

-- customer website (online ordering)
GRANT EXECUTE ON ROUTINE fn_get_menu, fn_search_menu, fn_get_addons, fn_get_store_info,
      fn_active_promotions, fn_check_order_status,
      sp_create_pickup_order, sp_record_online_payment TO nomi_web;

-- cashier / POS
GRANT EXECUTE ON ROUTINE fn_get_menu, fn_search_menu, fn_get_addons, fn_get_store_info,
      fn_active_promotions, fn_order_details, fn_calculate_order_total, fn_search_orders,
      fn_pending_online_orders,
      sp_create_order, sp_record_payment, sp_confirm_online_order, sp_cancel_order,
      sp_update_order_status TO nomi_cashier;

-- kitchen
GRANT EXECUTE ON ROUTINE fn_kitchen_queue, fn_order_details,
      sp_update_order_status, sp_record_waste TO nomi_kitchen;

-- owner (plus everything cashier and kitchen have)
GRANT EXECUTE ON ROUTINE fn_sales_report, fn_best_sellers, fn_addon_sales, fn_low_stock,
      fn_item_cost, fn_profit_report, fn_audit_report,
      sp_create_menu_item, sp_update_menu_item, sp_delete_menu_item,
      sp_create_addon, sp_update_addon, sp_set_recipe, sp_remove_recipe_line,
      sp_create_ingredient, sp_update_ingredient, sp_restock_ingredient, sp_adjust_stock,
      sp_create_expense, sp_delete_expense,
      sp_create_promotion, sp_update_promotion, sp_delete_promotion,
      sp_update_store_settings, sp_create_user, sp_deactivate_user,
      sp_expire_unpaid_orders TO nomi_owner;

-- NOT granted to anyone: fn_assert_role, fn_order_ingredient_usage, sp_add_order_items,
-- all trigger functions, and every table (direct SELECT/INSERT/UPDATE/DELETE is denied).
