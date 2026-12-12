"use strict";
// Shared by every script of the page: the data, the lookups and the small helpers. Each script is inlined into
// index.html by the site stage, and they share one scope. Text always goes in as text, never as markup.
var D = window.P8_DATA;
var SVG = "http://www.w3.org/2000/svg";
function el(tag, attrs, kids) {
  var e = document.createElement(tag);
  for (var k in attrs || {}) { if (k === "text") e.textContent = attrs[k]; else e.setAttribute(k, attrs[k]); }
  (kids || []).forEach(function (c) { if (c) e.appendChild(typeof c === "string" ? document.createTextNode(c) : c); });
  return e;
}
function svg(tag, attrs, kids) {
  var e = document.createElementNS(SVG, tag);
  for (var k in attrs || {}) { if (k === "text") e.textContent = attrs[k]; else e.setAttribute(k, attrs[k]); }
  (kids || []).forEach(function (c) { if (c) e.appendChild(c); });
  return e;
}
function fill(id, kids) { var e = document.getElementById(id); e.replaceChildren.apply(e, kids.filter(Boolean)); return e; }
function empty(words) { return el("p", { class: "empty", text: words }); }
function table(heads, rows) {
  var numeric = heads.map(function (h) { return h.charAt(0) === "#"; });
  var head = el("tr", {}, heads.map(function (h, i) { return el("th", numeric[i] ? { class: "num", text: h.slice(1) } : { text: h }); }));
  var body = rows.map(function (r) {
    return el("tr", {}, r.map(function (c, i) {
      var td = el("td", numeric[i] ? { class: "num" } : {});
      td.appendChild(typeof c === "object" && c !== null ? c : document.createTextNode(c === null || c === undefined ? "-" : String(c)));
      return td;
    }));
  });
  return el("table", {}, [el("thead", {}, [head]), el("tbody", {}, body)]);
}
function chip(word) { return el("span", { class: "chip " + word, text: STATUS[word] || word }); }
function when(t) { return t ? new Date(t * 1000).toISOString().slice(0, 16).replace("T", " ") + " UTC" : "-"; }
function secs(s) { return s === null || s === undefined ? "-" : (s < 120 ? s.toFixed(1) + " s" : (s / 60).toFixed(1) + " min"); }
var STATUS = { open: "open", doing: "in progress", done: "done", parked: "parked", none: "no card" };


// A fold says how many things it holds, in its heading, so it need not be opened to know.
function count(id, n) { document.getElementById(id + "-count").textContent = "(" + n + ")"; }

// The first few of a long list, and one control that shows the rest.
function recent(host, items, view, limit) {
  host.replaceChildren.apply(host, items.slice(0, limit).map(view));
  if (items.length <= limit) return;
  var more = el("button", { class: "more", type: "button", text: "Show all " + items.length });
  more.addEventListener("click", function () { recent(host, items, view, items.length); });
  host.appendChild(more);
}

var moduleById = {}, cardById = {}, clauseById = {};
function index() {
  D.modules.forEach(function (m) { moduleById[m.id] = m; });
  D.cards.forEach(function (c) { cardById[c.id] = c; });
  D.clauses.live.forEach(function (g) { g.clauses.forEach(function (c) { clauseById[c.id] = c; }); });
}

function clauseList(ids) {
  if (!ids.length) return empty("No live clauses.");
  return el("ul", {}, ids.map(function (id) {
    var c = clauseById[id] || { id: id, text: "" };
    return el("li", {}, [el("b", { text: c.id + " " }), c.text]);
  }));
}
