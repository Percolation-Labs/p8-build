"use strict";
// The board: the cards of the project, each with what the schematic says about it.
function fact(name, value) { return el("span", { "data-fact": name }, [el("span", { class: "soft", text: name + ": " }), value]); }
function cardView(c) {
  var m = moduleById[c.module], surface = c.surface && c.surface.length ? c.surface : [c.module];
  var b = el("button", { class: "card " + (STATUS[c.status] ? c.status : "none"), type: "button", "data-card": c.id }, [
    el("b", { text: c.title }),
    el("span", { class: "small" }, [chip(c.status), el("span", { class: "soft", text: " " + c.id + ", " + (c.owner || "nobody") })]),
    el("span", { "data-slot": c.id }),
    c.done ? el("span", { class: "small" }, [el("span", { class: "soft", text: "Closed: " }), when(c.done) + (c.secs !== null ? ", took " + secs(c.secs) : "")]) : null,
    el("span", { class: "sys small" }, [
      fact("Module", m ? m.name + ", " + m.layer + (m.tier ? ", tier " + m.tier : "") : c.module + ", not drawn in the schematic"),
      fact("Uses", names(uses(c.module))), fact("Used by", names(usedBy(c.module))), fact("Surface", names(surface))])]);
  b.addEventListener("click", function () {
    pick("box", c.module);
    document.getElementById("detail-title").scrollIntoView({ behavior: "smooth", block: "nearest" });
  });
  return b;
}

// The cards in play are shown in full, a column for each status: open, in progress, then any other the data holds.
// A column with more cards is given more of the width, so four cards in progress sit side by side on a wide page.
function board() {
  var columns = ["open", "doing"], shown = [];
  D.cards.forEach(function (c) { if (c.status !== "done" && columns.indexOf(c.status) < 0) columns.push(c.status); });
  var host = fill("board", columns.map(function (status) {
    var mine = D.cards.filter(function (c) { return c.status === status; });
    shown.push("minmax(160px, " + Math.max(1, Math.min(4, mine.length)) + "fr)");
    var title = (STATUS[status] || status) + " (" + mine.length + ")";
    return el("div", { class: "column", "data-status": status }, [el("b", { class: "cap", text: title }), el("div", { class: "cards" }, mine.map(cardView))]);
  }));
  host.style.setProperty("--columns", shown.join(" "));
  doneCards();
}

// Done cards only ever grow in number, so they are folded into one line with their count.
// Opened, the fold shows the ten closed last, newest first, and one control that shows them all.
var DONE_SHOWN = 10;
function doneCards() {
  var done = D.cards.filter(function (c) { return c.status === "done"; });
  done.sort(function (a, b) { return (b.done || 0) - (a.done || 0); });
  document.getElementById("done-count").textContent = done.length + " done";
  if (done.length) recent(document.getElementById("done"), done, cardView, DONE_SHOWN);
  else fill("done", [empty("No card is done yet.")]);
}
