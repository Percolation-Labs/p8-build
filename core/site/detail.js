"use strict";
// The details of the box or the arrow that was tapped.
function line(name, value) { return el("p", {}, [el("span", { class: "soft", text: name + ": " }), value]); }

function cardLine(card) {
  return el("li", {}, [chip(card.status), " " + card.title + " ", el("span", { class: "soft small", text: card.id + ", " + (card.owner || "nobody") +
    (card.claimed ? ", claimed " + when(card.claimed) : "") + (card.secs !== null ? ", took " + secs(card.secs) : "") })]);
}

function boxDetail(m) {
  var cards = cardsOf(m.id), runs = m.test_runs || {}, kids = [];
  kids.push(line("Module", m.id + " (" + m.layer + (m.tier ? ", tier " + m.tier : "") + ")"));
  kids.push(el("p", { class: "uses-line" }, [el("span", { class: "soft", text: "Uses: " }), names(uses(m.id))]));
  kids.push(el("p", { class: "usedby-line" }, [el("span", { class: "soft", text: "Used by: " }), names(usedBy(m.id))]));
  kids.push(el("h3", { text: "Cards" }));
  kids.push(cards.length ? el("ul", { class: "plain" }, cards.map(cardLine)) : empty("None. This module belongs to the design stage."));
  kids.push(el("h3", { text: "Clauses" }), clauseList(m.clauses));
  kids.push(el("h3", { text: "Tests" }));
  kids.push(line("Recorded runs", runs.runs ? runs.runs + ", last " + (runs.last_rc === 0 ? "passed" : "failed") + " in " + secs(runs.last_secs) : "none"));
  if (m.tests.length) kids.push(el("ul", { class: "small" }, m.tests.map(function (t) { return el("li", { text: t.split("::").pop() }); })));
  kids.push(el("h3", { text: "Fault score" }));
  kids.push(m.faults ? el("p", { text: m.faults.caught + " of " + m.faults.planted + " planted faults caught" })
                     : empty(D.faults ? "No faults were planted in this module." : "No fault results yet. Run p8b faults."));
  return { title: m.name, kids: kids };
}

function arrowDetail(key) {
  var ids = key.split(">"), a = moduleById[ids[0]], b = moduleById[ids[1]];
  return { title: a.name + " uses " + b.name, kids: [
    el("p", { text: a.name + " may import the interface of " + b.name + " and nothing behind it." }),
    line("From", a.id + " (" + a.layer + ")"), line("To", b.id + " (" + b.layer + ")"),
    el("h3", { text: "The contract of " + b.name + (b.prefix ? " (" + b.prefix + ")" : "") }), clauseList(b.clauses)] };
}

function pick(kind, key) {
  picked = { kind: kind, key: key };
  var d = kind === "box" ? boxDetail(moduleById[key]) : arrowDetail(key);
  document.getElementById("detail-title").textContent = d.title;
  fill("detail", d.kids);
  mark();
}
