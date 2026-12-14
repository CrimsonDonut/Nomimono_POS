CREATE OR REPLACE FUNCTION fn_list_categories() RETURNS SETOF categories LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp AS 'SELECT * FROM categories ORDER BY category_name';
CREATE OR REPLACE FUNCTION fn_list_menu() RETURNS SETOF menu_items LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp AS 'SELECT * FROM menu_items ORDER BY item_name';
CREATE OR REPLACE FUNCTION fn_list_ingredients() RETURNS SETOF ingredients LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp AS 'SELECT * FROM ingredients ORDER BY ingredient_name';
CREATE OR REPLACE FUNCTION fn_list_recipe(p_item_id INT) RETURNS SETOF recipes LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp AS 'SELECT * FROM recipes WHERE item_id = p_item_id ORDER BY ingredient_id';
CREATE OR REPLACE FUNCTION fn_list_addons() RETURNS SETOF addons LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp AS 'SELECT * FROM addons ORDER BY category_id, addon_name';
CREATE OR REPLACE FUNCTION fn_list_discounts() RETURNS SETOF discounts LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp AS 'SELECT * FROM discounts ORDER BY discount_name';
CREATE OR REPLACE FUNCTION fn_list_expenses(p_from DATE, p_to DATE) RETURNS SETOF expenses LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp AS 'SELECT * FROM expenses WHERE expense_date BETWEEN p_from AND p_to ORDER BY expense_date DESC';
CREATE OR REPLACE FUNCTION fn_list_users()
RETURNS TABLE (user_id INT, full_name VARCHAR, username VARCHAR, role VARCHAR, is_active BOOLEAN)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS 'SELECT u.user_id, u.full_name, u.username, u.role, u.is_active FROM users u ORDER BY u.full_name';

GRANT EXECUTE ON ROUTINE fn_list_categories TO nomi_cashier, nomi_owner;
GRANT EXECUTE ON ROUTINE fn_list_menu, fn_list_ingredients, fn_list_recipe, fn_list_addons,
    fn_list_discounts, fn_list_expenses, fn_list_users TO nomi_owner;

CREATE OR REPLACE FUNCTION fn_kitchen_queue()
RETURNS TABLE (order_id INT, order_no VARCHAR, order_type VARCHAR, status VARCHAR, created_at TIMESTAMPTZ, items TEXT)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.order_id, o.order_no, o.order_type, o.status, o.created_at,
           (SELECT string_agg(oi.quantity || 'x ' || m.item_name
                   || COALESCE(' + ' || (SELECT string_agg(a.addon_name ||
                          CASE WHEN x.quantity > 1 THEN ' x' || x.quantity ELSE '' END, ', ')
                        FROM order_item_addons x JOIN addons a USING (addon_id)
                        WHERE x.order_item_id = oi.order_item_id), '')
                   || COALESCE(' (' || oi.customization || ')', ''), '; ' ORDER BY oi.order_item_id)
              FROM order_items oi JOIN menu_items m ON m.item_id = oi.item_id
             WHERE oi.order_id = o.order_id)
    FROM orders o
    WHERE o.status IN ('pending','preparing','ready')
    ORDER BY o.created_at;
$$;

GRANT EXECUTE ON ROUTINE fn_low_stock() TO nomi_kitchen;

-- Owner console: paginated orders list (100 rows per page, newest first)
CREATE OR REPLACE FUNCTION fn_orders_page(p_limit INT, p_offset INT)
RETURNS TABLE (order_id INT, order_no VARCHAR, created_at TIMESTAMPTZ, cashier VARCHAR,
               order_type VARCHAR, status VARCHAR, method VARCHAR, total_amount NUMERIC)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT o.order_id, o.order_no, o.created_at, u.full_name, o.order_type, o.status, p.method, o.total_amount
    FROM (SELECT * FROM orders
          ORDER BY order_id DESC
          LIMIT LEAST(GREATEST(p_limit, 1), 100)      -- never more than 100 rows, whatever the caller asks
          OFFSET GREATEST(p_offset, 0)) o
    JOIN users u ON u.user_id = o.user_id
    LEFT JOIN payments p ON p.order_id = o.order_id
    ORDER BY o.order_id DESC
$$;

CREATE OR REPLACE FUNCTION fn_orders_count() RETURNS BIGINT
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS 'SELECT count(*) FROM orders';

GRANT EXECUTE ON ROUTINE fn_orders_page, fn_orders_count TO nomi_owner;