<?php require __DIR__.'/../config/auth.php'; require_page('owner'); ?>
<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>NOMI owner</title><link rel="stylesheet" href="assets/style.css">
<body><header><b>NOMIMONO owner</b><a href="pos.php">Register</a><a href="kitchen.php">Queue</a><button onclick="print()">Print / PDF</button><button onclick="logout()">Sign out</button></header>
<nav id="tabs"></nav>
<div id="filters"><label>From<input type="date" id="from"></label><label>To<input type="date" id="to"></label></div>
<main id="view"></main><dialog id="dlg"></dialog>
<script src="assets/app.js"></script><script src="assets/owner.js"></script></body></html>
