<?php require __DIR__ . '/../config/auth.php';
require_page('cashier', 'owner'); ?>
<!doctype html>
<html lang="en">
<title>NOMI receipt</title>
<?php require_once __DIR__ . '/head.php'; ?>

<body class="receipt">
  <main id="slip">Loading…</main><button class="primary" onclick="print()">Print</button> <a href="pos.php">Back to register</a>
  <script src="assets/app.js"></script>
  <script>
    (async () => {
      try {
        const {
          summary: s,
          items
        } = await api('pos', null, {
          action: 'order',
          order_id: new URLSearchParams(location.search).get('order_id')
        });
        if (!s) throw new Error('Order not found');
        const line = (a, b) => `<p class="line"><span>${a}</span><span>${b}</span></p>`;
        slip.innerHTML = `<img class="rlogo" src="assets/logo.png" alt=""><h2>NOMIMONO</h2><p>Order ${esc(s.order_no)}<br>${esc(s.created_at.slice(0,16))}<br>Cashier: ${esc(s.cashier)}<br>${s.order_type==='takeout'?'Takeout':'Dine in'}${s.status==='voided'?'<br><b>VOIDED</b>':''}</p><hr>` +
          items.map(i => line(`${i.quantity}× ${esc(i.item_name)}<small>${esc([i.addon_list,i.customization].filter(Boolean).join(', '))}</small>`, peso(i.line_total))).join('') +
          '<hr>' + line('Subtotal', peso(s.subtotal)) + (+s.discount_amount ? line(esc(s.discount_name), '-' + peso(s.discount_amount)) : '') +
          line('<b>Total</b>', `<b>${peso(s.total_amount)}</b>`) + line(esc(s.method), peso(s.amount_paid)) + line('Change', peso(s.change_given)) + '<p>Thank you!</p>';
      } catch (e) {
        slip.textContent = e.message
      }
    })();
  </script>
</body>

</html>