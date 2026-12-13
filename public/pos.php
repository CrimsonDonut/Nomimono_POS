<?php require __DIR__.'/../config/auth.php'; require_page('cashier','owner'); ?>
<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>NOMI register</title><link rel="stylesheet" href="assets/style.css">
<body class="pos"><header><b>NOMIMONO</b><span id="net" role="status"></span><span id="low" role="status"></span><a href="kitchen.php">Queue</a><?php if ($_SESSION['user']['role']==='owner'): ?><a href="owner.php">Owner</a><?php endif; ?><button id="receiptBtn">Receipts</button><button id="voidBtn">Void order</button><button id="cashBtn">Cash report</button><button onclick="logout()">Sign out</button></header>
<main><section><nav id="cats"></nav><div id="menu" class="grid"></div></section>
<aside><select id="type"><option value="dine_in">Dine in</option><option value="takeout">Takeout</option></select>
<ul id="cart"></ul><select id="disc"></select><p class="total">Total <b id="total"></b></p>
<select id="method"><option value="cash">Cash</option><option value="ewallet">E-wallet</option><option value="card">Card</option></select>
<input id="paid" type="number" min="0" step="0.01" placeholder="Amount received"><input id="ref" placeholder="Reference number" hidden>
<p id="change"></p><button id="pay" class="primary">Take payment</button></aside></main>
<dialog id="dlg"></dialog><script src="assets/app.js"></script><script src="assets/pos.js"></script></body></html>
