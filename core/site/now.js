"use strict";
// Working now: the first thing the page shows. Each active agent, its card, the minutes it has had the card in
// hand and its latest step, under one plain line that says where this comes from and how old it is.
// The tool writes the whole live state of the board to <project>/state.json on the board branch with every event.
// Served from <owner>.github.io/<repo>/ the page reads that file from the same repository every 30 seconds, and
// ?state=<url> points it at another copy. It asks only when the data says the file was there at the build. When the file cannot be read, and always when the page is opened from
// disk, the page shows what the build knew and says so.
var now = { url: null, state: null, tried: false };
var ACTIVE = { working: "working", blocked: "blocked" };

function stateUrl() {
  if (!/^https?:$/.test(location.protocol)) return null;
  var asked = new URLSearchParams(location.search).get("state");
  if (asked) return asked;
  var host = /^([^.]+)\.github\.io$/.exec(location.hostname), repo = location.pathname.split("/")[1], st = D.state;
  if (!host || !repo || !st || !st.written) return null;
  return "https://raw.githubusercontent.com/" + host[1] + "/" + repo + "/" + st.branch + "/" + encodeURIComponent(st.project) + "/state.json";
}

// What the build knew: every card in progress with its owner, and the last progress recorded for it.
function snapshotAgents() {
  return D.cards.filter(function (c) { return c.status === "doing"; }).map(function (c) {
    var f = flashes[c.id] || {};
    return { agent: c.owner, card: c.id, state: "working", claimed: c.claimed, step: f.step, of: f.of, note: f.note || f.doing, signed: f.t };
  });
}
function liveAgents(s) {
  return s.agents.map(function (a) {
    var signed = typeof a.last_sign_minutes_ago === "number" ? s.written - a.last_sign_minutes_ago * 60 : null;
    return { agent: a.agent, card: a.card, state: a.state, reason: a.reason, claimed: a.claimed, step: a.step, of: a.of, note: a.note || a.doing, signed: signed };
  });
}

function minutes(t) {
  var min = Math.max(0, Math.round((Date.now() / 1000 - t) / 60));
  return min < 120 ? min + " min" : Math.floor(min / 60) + " h " + (min % 60) + " min";
}
function agentLine(a) {
  var card = cardById[a.card], stepped = typeof a.step === "number";
  var step = (stepped ? "step " + a.step + " of " + a.of + (a.note ? ", " + a.note : "") : "no step flashed yet") + (a.signed ? (stepped ? ", " : ", last sign ") + ago(a.signed) : "");
  return el("li", { "data-working": a.agent || "" }, [el("b", { text: (a.agent || "Someone") + " " }), el("span", { class: "chip " + (a.state === "blocked" ? "FAIL" : "doing"), text: a.state }), " ",
    card ? el("span", { text: card.title + " " }) : null, el("span", { class: card ? "soft small" : "", text: a.card }),
    el("span", { class: "small facts" }, [a.claimed ? fact("In hand", minutes(a.claimed)) : null, fact("Latest", step),
      a.state === "blocked" && a.reason ? fact("Blocked", a.reason) : null])]);
}

function ageLine() {
  var built = "the last build knew, at " + D.generated.replace("T", " ").replace("Z", " UTC") + " (" + ago(Date.parse(D.generated) / 1000) + ")";
  if (now.state) return "Live from the board: written " + ago(now.state.written) + ", at " + when(now.state.written) + ". Read again every 30 seconds.";
  if (!now.url) return "Not live. This is what " + built + ". Served from its site, this page reads the board live.";
  if (now.tried) return "Not live. The board's state could not be read, so this is what " + built + ". Trying again every 30 seconds.";
  return "Reading the board. Until it answers this is what " + built + ".";
}

function workingNow() {
  var all = now.state ? liveAgents(now.state) : snapshotAgents();
  var active = all.filter(function (a) { return ACTIVE[a.state]; }), silent = all.filter(function (a) { return a.state === "silent"; });
  document.getElementById("now-count").textContent = "(" + active.length + ")";
  document.getElementById("now-age").textContent = ageLine();
  fill("now", [active.length ? el("ul", { class: "plain now" }, active.map(agentLine)) : empty("Nobody is working now."),
    silent.length ? el("p", { class: "soft small", id: "now-silent", text: "Holding a card with no sign of work: " +
      silent.map(function (a) { return a.agent + " on " + a.card + (a.signed ? ", last sign " + ago(a.signed) : ""); }).join("; ") + "." }) : null]);
}

// The live state replaces the build's snapshot of who holds which card. A card the build never saw is added.
function takeState(s) {
  var before = JSON.stringify(D.cards.map(function (c) { return [c.id, c.status, c.owner]; }));
  s.agents.forEach(function (a) {
    var c = cardById[a.card];
    if (!c && moduleById[a.module]) {
      c = { id: a.card, module: a.module, title: a.card, box: [], surface: a.surface || [a.module], claimed: null, done: null, secs: null, commits: 0, progress: null };
      D.cards.push(c); cardById[c.id] = c;
    }
    if (!c) return;
    c.status = a.state === "finished" ? "done" : "doing"; c.owner = a.agent; c.claimed = a.claimed || c.claimed;
    if (typeof a.step === "number" && a.state !== "finished") flashes[c.id] = { t: s.written - (a.last_sign_minutes_ago || 0) * 60, agent: a.agent, card: c.id, step: a.step, of: a.of, note: a.note || a.doing };
  });
  (s.open_cards || s.open_unheld || []).forEach(function (id) { if (cardById[id]) { cardById[id].status = "open"; cardById[id].owner = null; } });
  if (before !== JSON.stringify(D.cards.map(function (c) { return [c.id, c.status, c.owner]; }))) { board(); draw(); }
}

// A read that fails changes nothing: the page keeps the last state it has, and its age keeps counting.
function readState() {
  fetch(now.url, { cache: "no-store" }).then(function (r) { return r.ok ? r.json() : null; }).catch(function () { return null; }).then(function (s) {
    now.tried = true;
    if (s && Array.isArray(s.agents) && typeof s.written === "number") { now.state = s; takeState(s); }
    workingNow(); refresh();
  });
}
function watch() {
  now.url = stateUrl();
  workingNow();
  if (now.url) readState();
  setInterval(now.url ? readState : workingNow, 30000);
}
