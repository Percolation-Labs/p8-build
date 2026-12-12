"use strict";
// Live progress. Agents flash where they are onto the signal branch, one small file each.
// Served from <owner>.github.io/<repo>/ the page reads the files of the agents the data names, the ones that had
// flashed when it was built, from the same repository every 30 seconds. It asks for no file that may not be there.
// ?signal=<base url> points it elsewhere. Opened from disk it asks for nothing and shows the progress the build knew.
var flashes = {}; // card id -> the latest flash for it: {t, agent, card, step, of, note}
var live = { base: null, tried: false, at: null, heard: 0 };

function signalBase() {
  if (!/^https?:$/.test(location.protocol) || !D.signal) return null;
  var asked = new URLSearchParams(location.search).get("signal");
  if (asked) return asked.replace(/\/+$/, "");
  var host = /^([^.]+)\.github\.io$/.exec(location.hostname), repo = location.pathname.split("/")[1];
  return host && repo ? "https://raw.githubusercontent.com/" + host[1] + "/" + repo + "/" + D.signal.branch : null;
}

function ago(t) {
  var s = Math.max(0, Date.now() / 1000 - t);
  return s < 60 ? "just now" : s < 5400 ? Math.round(s / 60) + " min ago" : s < 172800 ? Math.round(s / 3600) + " h ago" : Math.round(s / 86400) + " days ago";
}

// A flash is shown on a card in progress, and on a card the build saw waiting if the flash is newer than the build.
function shows(c) {
  var f = flashes[c.id];
  return !!f && (c.status === "doing" || (c.status !== "done" && f.t * 1000 > Date.parse(D.generated)));
}
function progressView(c) {
  var f = flashes[c.id], of = Math.max(1, Number(f.of) || 1), step = Math.max(0, Math.min(of, Number(f.step) || 0));
  var bar = el("span", { class: "bar", role: "progressbar", "aria-valuemin": "0", "aria-valuemax": String(of), "aria-valuenow": String(step) },
    [el("i", { style: "width:" + (100 * step / of) + "%" })]);
  return el("span", { class: "progress" }, [bar,
    el("span", { class: "small" }, [el("b", { text: "Step " + step + " of " + of }), f.note ? " " + f.note : ""]),
    el("span", { class: "soft small", text: (f.agent || c.owner || "someone") + " flashed " + ago(f.t) })]);
}
// How long a card in progress has been held, counted from its claim to now.
function inHand(c) {
  if (c.status !== "doing" || !c.claimed) return null;
  var min = Math.max(0, Math.round((Date.now() / 1000 - c.claimed) / 60));
  return el("span", { class: "small hand" }, [el("span", { class: "soft", text: "In hand: " }), min < 120 ? min + " min" : Math.floor(min / 60) + " h " + (min % 60) + " min"]);
}
function following() { return !!live.base && D.signal.agents.length > 0; }
function refresh() {
  document.querySelectorAll("[data-slot]").forEach(function (slot) {
    var c = cardById[slot.getAttribute("data-slot")];
    slot.replaceChildren.apply(slot, [inHand(c), shows(c) ? progressView(c) : null].filter(Boolean));
  });
  var clock = live.at ? new Date(live.at).toTimeString().slice(0, 8) : null;
  var words = !live.base ? "Progress is as of that build too. Served from its site, this page follows progress live."
    : !following() ? "No agent had flashed when this was built, so progress is as of that build too."
    : clock ? "Progress is live: last read at " + clock + " from " + live.heard + " of " + D.signal.agents.length + " agents, and read again every 30 seconds."
    : live.tried ? "Progress could not be read from the signal, so it is as of that build too. Trying again every 30 seconds."
    : "Progress is live: reading now.";
  if (now.state) words = "The cards, who holds them and their progress are live, from the state of the board. The rest of this page is as of that build.";
  else if (following()) words += " Everything else on this page is as of that build.";
  document.getElementById("live").textContent = words;
}

function hear(agent) {
  var url = live.base + "/" + encodeURIComponent(D.signal.project) + "/" + encodeURIComponent(agent) + ".json";
  return fetch(url, { cache: "no-store" }).then(function (r) { return r.ok ? r.json() : null; }).catch(function () { return null; });
}
// A fetch that fails changes nothing: the card keeps the last flash the page has.
function poll() {
  Promise.all(D.signal.agents.map(hear)).then(function (heard) {
    var good = heard.filter(function (f) { return f && typeof f.t === "number" && typeof f.card === "string"; });
    good.forEach(function (f) { if (cardById[f.card] && (!flashes[f.card] || f.t >= flashes[f.card].t)) flashes[f.card] = f; });
    live.tried = true;
    if (good.length) { live.at = Date.now(); live.heard = good.length; }
    refresh();
  });
}
function follow() {
  D.cards.forEach(function (c) { if (c.progress) flashes[c.id] = c.progress; });
  live.base = signalBase();
  refresh();
  if (!following()) return;
  poll();
  setInterval(poll, 30000);
}
