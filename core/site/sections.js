"use strict";
// The sections under the board: tables and lists. Each one that grows with the project is a fold with its count.
function build() {
  var st = D.build.stages;
  if (!st.length) return fill("build", [empty("This site was written on its own, not as part of a build. Run p8b build to see the stages here.")]);
  var rows = st.map(function (s) { return [s.name, chip(s.result), s.seconds.toFixed(2), s.gates ? "gates" : "reports", s.summary]; });
  var bad = st.filter(function (s) { return s.detail.length; }).map(function (s) {
    return el("div", {}, [el("h3", { text: s.name }), el("pre", { text: s.detail.join("\n") })]);
  });
  fill("build", [table(["Stage", "Result", "#Seconds", "Role", "Summary"], rows)].concat(bad));
}

// One build covers every merge since the last clean trunk. Merges per break is read off the recorded builds.
function trunk() {
  var t = D.trunk, kids = [];
  count("trunk", t ? t.builds.length : 0);
  if (!t) return fill("trunk", [empty("This data has no trunk builds.")]);
  function culprit(b) { return b.first_bad ? b.first_bad.slice(0, 8) + " " + (b.subject || "") : "-"; }
  if (t.last) {
    var l = t.last;
    kids.push(el("p", {}, [el("span", { class: "soft", text: "This build: " }), chip(l.broke ? "FAIL" : "PASS"),
      " commit " + l.commit.slice(0, 8) + ", " + (l.covered === null ? "merges not counted, no p8-good to count from" : l.covered + " merges since the last clean trunk")]));
    if (l.first_bad) kids.push(el("p", {}, [el("span", { class: "soft", text: "Broken by: " }),
      culprit(l) + ". Card: " + (l.card || "none, the design stage") + ". Agent: " + (l.agent || "none") + "."]));
  }
  if (t.builds.length) {
    kids.push(el("p", { text: t.builds.length + " recorded builds covered " + t.merges + " merges and broke " + t.breaks + " times" +
      (t.breaks ? ": " + (t.merges / t.breaks).toFixed(1) + " merges per break." : ".") }));
    kids.push(table(["When", "Commit", "Result", "#Merges covered", "Broken by", "Card", "Agent"], t.builds.slice().reverse().map(function (b) {
      return [when(b.t), b.commit.slice(0, 8), chip(b.broke ? "FAIL" : "PASS"), b.covered, culprit(b), b.card, b.agent]; })));
  } else kids.push(empty("No trunk build has been recorded on the p8-builds branch yet."));
  fill("trunk", kids);
}

function faults() {
  var f = D.faults;
  count("faults", f ? f.caught + " of " + f.planted + " caught" : 0);
  if (!f) return fill("faults", [empty("No fault results yet. Run p8b faults.")]);
  var per = f.modules.map(function (m) { return [m.module, m.planted, m.caught, m.planted - m.caught]; });
  fill("faults", [
    el("p", { text: f.caught + " of " + f.planted + " planted faults were caught." }),
    table(["Module", "#Planted", "#Caught", "#Uncaught"], per),
    el("h3", { text: "Tests that catch nothing of their own (" + f.idle_tests.length + " of " + f.tests.length + ")" }),
    f.idle_tests.length ? el("ul", { class: "small" }, f.idle_tests.map(function (t) { return el("li", { text: t }); })) : empty("None.")]);
}

function agents() {
  var rows = D.agents.map(function (a) { return [a.agent, a.trunk_commits, a.claims, a.closed, a.test_runs, when(a.last_seen)]; });
  count("agents", rows.length);
  fill("agents", [table(["Agent", "#Commits on trunk", "#Claims", "#Closed", "#Test runs", "Last seen on the board"], rows)]);
}

// What was said on the board, counted by kind. The messages themselves are in Git.
function events() {
  var kinds = Object.keys(D.events.by_kind).map(function (k) { return [k, D.events.by_kind[k]]; });
  kinds.sort(function (a, b) { return b[1] - a[1]; });
  count("events", D.events.count);
  fill("events", [kinds.length ? table(["Kind", "#Messages"], kinds) : empty("Nothing has been said on the board yet.")]);
}

// A setting is a leaf of the settings: a group of settings is not counted, each value in it is.
function leaves(v) {
  if (!v || typeof v !== "object" || Array.isArray(v)) return 1;
  return Object.keys(v).reduce(function (n, k) { return n + leaves(v[k]); }, 0);
}
function settings() {
  count("settings", leaves(D.settings || {}));
  document.getElementById("settings").textContent = JSON.stringify(D.settings, null, 2);
}

function clauses() {
  var c = D.clauses, n = 0;
  c.live.forEach(function (g) { n += g.clauses.length; });
  count("stories", c.stories.length);
  count("clauses", n);
  fill("stories", [c.stories.length ? clauseList(c.stories.map(function (s) { return s.id; })) : empty("No acceptance story has been written yet.")]);
  var groups = c.live.map(function (g) {
    var owner = g.module && moduleById[g.module] ? ": " + moduleById[g.module].name : "";
    return el("div", {}, [el("h3", { text: g.prefix + owner }), clauseList(g.clauses.map(function (x) { return x.id; }))]);
  });
  var dead = c.superseded.length ? el("div", {}, [el("h3", { text: "Superseded" }), el("ul", {}, c.superseded.map(function (x) {
    return el("li", {}, [el("del", { text: x.id + " " + x.text })]); }))]) : null;
  fill("clauses", groups.length || dead ? groups.concat([dead]) : [empty("No clauses yet.")]);
}
