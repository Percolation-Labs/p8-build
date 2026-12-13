"use strict";
// Replay: choose a motif and one of its instances, and step through it on the schematic. Each step lights the
// modules it names and draws the asks it names, and says its time, its agent and what it meant. Every word of what
// it meant is written by the build from the board's record; this script only shows it.
var replay = { motif: null, instance: null, at: 0 };

function motifs() { return D.motifs || []; }
function motifById(id) { return motifs().filter(function (m) { return m.id === id; })[0] || null; }
function stepNow() { return replay.instance ? replay.instance.steps[replay.at] : null; }
function stamp(t) { return new Date(t * 1000).toISOString().slice(0, 19).replace("T", " ") + " UTC"; }

function option(value, words, chosen) {
  var o = el("option", { value: value, text: words });
  if (chosen) o.setAttribute("selected", "selected");
  return o;
}

// The instances of a motif, newest first, so the latest one is where a person starts.
function instanceChoices(m) {
  return m.instances.slice().reverse().map(function (i) {
    return option(i.id, stamp(i.from).slice(0, 16) + " · " + i.title, replay.instance && replay.instance.id === i.id);
  });
}

function chooseMotif(id) {
  replay.motif = motifById(id);
  var all = replay.motif ? replay.motif.instances : [];
  replay.instance = all.length ? all[all.length - 1] : null;
  replay.at = 0;
  showReplay();
}

function chooseInstance(id) {
  replay.instance = replay.motif.instances.filter(function (i) { return i.id === id; })[0] || null;
  replay.at = 0;
  showReplay();
}

function go(by) {
  if (!replay.instance) return;
  replay.at = Math.max(0, Math.min(replay.instance.steps.length - 1, replay.at + by));
  showReplay();
}

function button(words, label, by, off) {
  var b = el("button", { type: "button", class: "more step-button", "aria-label": label, text: words });
  if (off) b.setAttribute("disabled", "disabled");
  b.addEventListener("click", function () { go(by); });
  return b;
}

function stepList(i) {
  return el("ol", { class: "steps small" }, i.steps.map(function (s, n) {
    var li = el("li", { class: n === replay.at ? "now-step" : "" }, [el("b", { text: s.act }), " " + stamp(s.t).slice(11) + " " + (s.agent || "")]);
    li.addEventListener("click", function () { replay.at = n; showReplay(); });
    return li;
  }));
}

function showReplay() {
  var host = document.getElementById("replay"), all = motifs();
  if (!all.length) { fill("replay", [empty("This data holds no motifs. Rebuild the site with a newer p8b.")]); return; }
  var pickMotif = el("select", { id: "replay-motif", "aria-label": "Motif" }, all.map(function (m) {
    return option(m.id, m.name + " (" + m.instances.length + ")", replay.motif && replay.motif.id === m.id);
  }));
  pickMotif.addEventListener("change", function () { chooseMotif(pickMotif.value); });
  var kids = [el("h3", { text: "Replay a motif" }), pickMotif];
  if (replay.motif && !replay.instance) kids.push(empty("The board's record holds no instance of this motif."));
  if (replay.instance) kids = kids.concat(instanceView(replay.instance));
  host.replaceChildren.apply(host, kids);
  lightReplay();
}

function instanceView(i) {
  var pick = el("select", { id: "replay-instance", "aria-label": "Instance" }, instanceChoices(replay.motif));
  pick.addEventListener("change", function () { chooseInstance(pick.value); });
  var s = stepNow(), last = i.steps.length - 1;
  return [pick,
    el("div", { class: "step-bar" }, [button("Back", "Step back", -1, replay.at === 0),
      el("span", { id: "replay-count", text: "Step " + (replay.at + 1) + " of " + i.steps.length }),
      button("Next", "Next step", 1, replay.at === last)]),
    el("div", { class: "step-now", id: "replay-step", "aria-live": "polite" }, [
      el("p", {}, [el("b", { text: stamp(s.t) }), el("span", { class: "soft", text: " · " + (s.agent || "nobody") + " · " + s.act })]),
      el("p", { text: s.says })]),
    stepList(i)];
}

// Light the step in play on the drawing: its modules, and its asks as dashed lines over the arrows.
function lightReplay() {
  var root = document.querySelector("#drawing svg"), s = stepNow();
  if (!root) return;
  var old = document.getElementById("asks");
  if (old) old.remove();
  root.classList.toggle("replaying", !!s);
  document.querySelectorAll("#drawing a[data-kind=box]").forEach(function (a) {
    a.classList.toggle("lit", !!s && s.nodes.indexOf(a.getAttribute("data-key")) >= 0);
  });
  if (!s || !s.asks.length) return;
  var L = layout(document.getElementById("drawing").clientWidth || 800), g = svg("g", { id: "asks" });
  s.asks.forEach(function (k) {
    if (!L.at[k.from] || !L.at[k.to]) return;
    var p = arrowPath(L.at[k.from], L.at[k.to], L.W);
    g.appendChild(svg("path", { class: "ask " + s.act.replace(/ /g, "-"), d: p.d }));
    g.appendChild(head(p.tip, p.from));
  });
  root.appendChild(g);
}

function startReplay() {
  var all = motifs();
  if (all.length) chooseMotif(all[0].id); else showReplay();
}
