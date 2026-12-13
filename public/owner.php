<?php require __DIR__.'/../config/auth.php'; require_page('owner'); ?>
<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>NOMI owner</title><link rel="stylesheet" href="assets/style.css">
<body class="app"><?php require __DIR__.'/../config/rail.php'; rail('dashboard','Store operations'); ?>
<nav id="tabs" class="pills"></nav><div id="filters"><label>From<input type="date" id="from"></label><label>To<input type="date" id="to"></label></div>
<div id="view"></div><dialog id="dlg"></dialog><script src="assets/app.js"></script><script src="assets/owner.js"></script></body></html>
