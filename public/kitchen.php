<?php require __DIR__.'/../config/auth.php'; require_page('kitchen','cashier','owner'); ?>
<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>NOMI kitchen</title><link rel="stylesheet" href="assets/style.css">
<body><header><b>Kitchen queue</b><span id="net" role="status"></span><a href="index.php">Home</a><button onclick="logout()">Sign out</button></header>
<div id="orders" class="grid"></div><script src="assets/app.js"></script><script src="assets/kitchen.js"></script></body></html>
