"use strict";
// The schematic, drawn from the data. Rows are tiers, in the order the schematic gives them,
// then layers from the top of the design down. A row too long for the page wraps onto more lines.
var picked = null; // what was tapped: {kind: "box" | "arrow", key: string}
var hover = null; // the id of the box under the pointer
var LAYERS = ["composition", "domain", "utility", "aspect", "group"];
function rows() {
  var names = D.project.tiers.concat(LAYERS), byRow = {};
  D.modules.forEach(function (m) {
    var row = m.tier || m.layer || "other";
    if (names.indexOf(row) < 0) names.push(row);
    (byRow[row] = byRow[row] || []).push(m);
  });
  return names.filter(function (n) { return byRow[n]; }).map(function (n) { return { name: n, modules: byRow[n] }; });
}

// A module may have several cards. Its box takes the most active state among them. A parked card colours nothing.
function cardsOf(id) { return D.cards.filter(function (c) { return c.module === id; }); }
function moduleState(id) {
  var cs = cardsOf(id), n = {};
  cs.forEach(function (c) { n[c.status] = (n[c.status] || 0) + 1; });
  var owners = cs.filter(function (c) { return c.status === "doing" && c.owner; }).map(function (c) { return c.owner; });
  if (!cs.length) return { status: "none", words: "no card" };
  if (n.doing) return { status: "doing", words: owners.length === 1 ? owners[0] : n.doing + " in progress" };
  if (n.open) return { status: "open", words: n.open + " open" };
  if (n.done) return { status: "done", words: cs.length === 1 ? "done" : n.done + " done" };
  return { status: n.parked ? "parked" : "none", words: n.parked ? "parked" : Object.keys(n).join(", ") };
}

// What a module uses and what uses it, read off the arrows.
function uses(id) { return D.arrows.filter(function (a) { return a.from === id; }).map(function (a) { return a.to; }); }
function usedBy(id) { return D.arrows.filter(function (a) { return a.to === id; }).map(function (a) { return a.from; }); }
function names(ids) { return ids.length ? ids.map(function (i) { return moduleById[i] ? moduleById[i].name : i; }).join(", ") : "nothing"; }
// An aspect is open to every module, so an arrow to one says nothing and is not drawn.
function drawn(ar) { return [ar.from, ar.to].every(function (i) { return moduleById[i] && moduleById[i].layer !== "aspect"; }); }

var BOX = { h: 62, min: 108, max: 176, arc: 34, rowGap: 30, pad: 6 };
function layout(width) {
  var W = Math.max(320, width), gapX = W < 520 ? 10 : 18, at = {}, labels = [], y = 0, lineNo = 0;
  var per = Math.max(1, Math.floor((W - 2 * BOX.pad + gapX) / (BOX.min + gapX)));
  var widest = Math.min(per, Math.max.apply(null, rows().map(function (r) { return r.modules.length; })));
  var boxW = Math.min(BOX.max, (W - 2 * BOX.pad - gapX * (widest - 1)) / widest);
  rows().forEach(function (r) {
    labels.push({ name: r.name, y: y + 14 });
    var each = Math.ceil(r.modules.length / Math.ceil(r.modules.length / per)); // wrapped lines are kept even
    for (var i = 0; i < r.modules.length; i += each) {
      var some = r.modules.slice(i, i + each), x0 = (W - some.length * boxW - (some.length - 1) * gapX) / 2;
      y += BOX.arc; // room above each line for the arrows that arc along it
      some.forEach(function (m, k) { at[m.id] = { x: x0 + k * (boxW + gapX), y: y, w: boxW, h: BOX.h, row: lineNo }; });
      y += BOX.h; lineNo += 1;
    }
    y += BOX.rowGap;
  });
  return { W: W, H: y - BOX.rowGap + 8, at: at, labels: labels };
}

// An arrow leaves the side of a box that faces the other box, a little towards it, so arrows fan out and do not pile up.
function port(a, b, W) {
  var lean = Math.max(-1, Math.min(1, (b.x - a.x) / (W / 2)));
  return { x: a.x + a.w / 2 + lean * a.w * 0.36, y: b.row > a.row ? a.y + a.h : a.y };
}
function arrowPath(a, b, W) {
  var p = port(a, b, W), q = port(b, a, W);
  if (a.row !== b.row) {
    var k = Math.max(24, Math.abs(q.y - p.y) / 2), s = q.y > p.y ? 1 : -1, c = { x: q.x, y: q.y - s * k };
    return { d: "M" + p.x + " " + p.y + " C" + p.x + " " + (p.y + s * k) + " " + c.x + " " + c.y + " " + q.x + " " + q.y, tip: q, from: c };
  }
  // Two boxes on one line: the arrow arcs over the line, clear of any box between them.
  var lift = Math.min(BOX.arc - 4, 12 + Math.abs(q.x - p.x) / 14), m = { x: (p.x + q.x) / 2, y: a.y - lift * 1.3 };
  return { d: "M" + p.x + " " + a.y + " Q" + m.x + " " + m.y + " " + q.x + " " + a.y, tip: { x: q.x, y: a.y }, from: m };
}

function head(tip, from) {
  var ang = Math.atan2(tip.y - from.y, tip.x - from.x), s = 9, w = 0.45;
  var p1 = [tip.x - s * Math.cos(ang - w), tip.y - s * Math.sin(ang - w)], p2 = [tip.x - s * Math.cos(ang + w), tip.y - s * Math.sin(ang + w)];
  return svg("polygon", { class: "head", points: tip.x + "," + tip.y + " " + p1.join(",") + " " + p2.join(",") });
}

function link(kind, key, label, cls, kids) {
  var a = svg("a", { class: cls, tabindex: "0", role: "button", "aria-label": label, "data-kind": kind, "data-key": key }, kids);
  function go(e) { e.preventDefault(); e.stopPropagation(); pick(kind, key); }
  a.addEventListener("click", go);
  a.addEventListener("keydown", function (e) { if (e.key === "Enter" || e.key === " ") go(e); });
  if (kind === "box") {
    a.addEventListener("mouseenter", function () { hover = key; mark(); });
    a.addEventListener("mouseleave", function () { hover = null; mark(); });
  }
  return a;
}

// A name is never cut. It is set on one line if it fits, on two if it breaks at a space, and smaller if it must be.
function fit(words, width) {
  for (var size = 14; size >= 11; size -= 1) {
    var max = Math.floor(width / (size * 0.6)), cut = words.lastIndexOf(" ", max);
    if (words.length <= max) return { size: size, lines: [words] };
    if (cut > 0 && words.length - cut - 1 <= max) return { size: size, lines: [words.slice(0, cut), words.slice(cut + 1)] };
  }
  return { size: 11, lines: [words] };
}
function label(words, cx, y, width, cls) {
  var f = fit(words, width), t = svg("text", { class: cls, "text-anchor": "middle", "font-size": f.size });
  f.lines.forEach(function (l, i) { t.appendChild(svg("tspan", { x: cx, y: y + (i - (f.lines.length - 1) / 2) * (f.size + 2), text: l })); });
  return t;
}

function box(m, b) {
  var st = moduleState(m.id), cx = b.x + b.w / 2, two = fit(m.name, b.w - 10).lines.length > 1 ? 1 : 0;
  return link("box", m.id, m.name + ", " + st.words, "box " + (STATUS[st.status] ? st.status : "none"), [
    svg("rect", { class: "back", x: b.x, y: b.y, width: b.w, height: b.h, rx: 6 }),
    svg("g", { class: "face" }, [svg("rect", { x: b.x, y: b.y, width: b.w, height: b.h, rx: 6 }),
      label(m.name, cx, b.y + 27 - 4 * two, b.w - 10, "name"), label(st.words, cx, b.y + 48 + 5 * two, b.w + 14, "who")])]);
}

// Arrows sit under the boxes, so a strong arrow never crosses a name. mark() puts the ones in play above the faint ones.
function draw() {
  var host = document.getElementById("drawing"), L = layout(host.clientWidth || 800);
  var under = svg("g", { id: "under" }), boxes = svg("g", {});
  var root = svg("svg", { viewBox: "0 0 " + L.W + " " + L.H, role: "group", "aria-label": "Schematic of " + D.project.name }, [under, boxes]);
  L.labels.forEach(function (l) { root.insertBefore(svg("text", { class: "tier", x: 2, y: l.y, text: l.name }), under); });
  D.arrows.filter(drawn).forEach(function (ar) {
    var p = arrowPath(L.at[ar.from], L.at[ar.to], L.W);
    under.appendChild(link("arrow", ar.from + ">" + ar.to, ar.from + " uses " + ar.to, "arrow", [
      svg("path", { class: "seen", d: p.d }), head(p.tip, p.from), svg("path", { class: "hit", d: p.d })]));
  });
  D.modules.forEach(function (m) { boxes.appendChild(box(m, L.at[m.id])); });
  root.addEventListener("click", function () { picked = null; mark(); });
  host.replaceChildren(root);
  mark();
  lightReplay();
}

// The box in play is the one under the pointer, else the one tapped. Its arrows out are "uses", its arrows in are "used by".
function mark() {
  var arrow = !hover && picked && picked.kind === "arrow" ? picked.key.split(">") : null;
  var me = hover || (picked && picked.kind === "box" ? picked.key : null);
  var out = me ? uses(me) : arrow ? [arrow[1]] : [], into = me ? usedBy(me) : arrow ? [arrow[0]] : [];
  var svgRoot = document.querySelector("#drawing svg"), under = document.getElementById("under");
  svgRoot.classList.toggle("focused", !!(me || arrow));
  document.querySelectorAll("#drawing a").forEach(function (a) {
    var key = a.getAttribute("data-key"), ends = key.split(">"), isBox = a.getAttribute("data-kind") === "box";
    var isOut = isBox ? out.indexOf(key) >= 0 : (me ? ends[0] === me : !!arrow && key === arrow.join(">"));
    var isIn = isBox ? into.indexOf(key) >= 0 : (!!me && ends[1] === me);
    a.classList.toggle("picked", isBox && key === me);
    a.classList.toggle("uses", isOut);
    a.classList.toggle("usedby", isIn && !isOut);
    if (!isBox && (isOut || isIn)) under.appendChild(a);
  });
}
