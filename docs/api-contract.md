# NOMI API Contract

All endpoints are under `/api/`. Reply: `{"ok":true,"data":...}` or `{"ok":false,"error":"..."}`.

1. `GET api/auth.php` returns `{user, csrf}`.
2. Every POST sends JSON and the header `X-CSRF-Token`.
3. Log in: POST `{"action":"login","username":"","password":""}`. Log out: `{"action":"logout"}`.
   Both return a new or current `csrf`; keep the latest.

Choose the operation with `action` (query string for GET, body for POST).
Anything that changes data must be POST. Numbers in replies may arrive as strings.

## Order body (pos.php `create`)
    {"action":"create","client_uuid":"<uuid>","order_type":"dine_in|takeout",
     "discount_id":null,"payment_method":"cash|ewallet|card","amount_paid":500,"provider_ref":null,
     "items":[{"item_id":1,"quantity":2,"customization":"less sugar",
               "addons":[{"addon_id":1,"quantity":1}]}]}
Returns `[{p_order_id, p_change}]`.

`sync`: `{"action":"sync","orders":[...]}`, same fields (cash only) plus `created_at`.
Returns one result per order; remove only those with `ok: true` from the device queue.

## Actions and fields
The action lists in `public/api/pos.php`, `kitchen.php` and `owner.php` name every action
and its fields (`?` = optional, `@uid` = filled by the server).
`preview` needs POST (it sends `items`). Status flow: pending, preparing, ready, completed.
