"use strict";
// Play an edge: choose an edge of the schematic and see what crosses it. An edge that names a global type shows the
// type and plays sample values of it, one at a time. The build generates the samples from the type's definition;
// this script only shows them.
var played = { edge: null, sample: 0 };

function edgeWords(e) { return e.from + " " + (e.carries ? "hands " + e.carries + " to" : (e.does || "reaches")) + " " + e.to; }

function typeView(t) {
  if (!t.definition) {
    return [empty("The types module defines no " + t.name + " the build can read yet, so there are no sample values to play.")];
  }
  var kids = [el("pre", { text: JSON.stringify(t.definition, null, 1) })];
  if (!t.samples.length) return kids.concat([empty("The build generated no sample of " + t.name + ".")]);
  var shown = el("pre", { id: "edge-sample", text: JSON.stringify(t.samples[played.sample % t.samples.length], null, 1) });
  var next = el("button", { type: "button", class: "more", text: "Play the next sample (" + (played.sample % t.samples.length + 1) + " of " + t.samples.length + ")" });
  next.addEventListener("click", function () { played.sample += 1; showEdges(); });
  return kids.concat([next, shown]);
}

function edgeView(e) {
  var kids = [el("p", { text: edgeWords(e) })];
  if (e.thing) kids.push(line("Thing", e.thing.id + ", owned by " + e.thing.owner + (e.thing.about ? ": " + e.thing.about : "")));
  kids.push(el("h3", { text: e.type ? "Global type " + e.type.name : "No global type" }));
  return kids.concat(e.type ? typeView(e.type) : [empty("This edge names no global type, so it has nothing to play.")]);
}

function showEdges() {
  var all = D.edges || [], typed = all.filter(function (e) { return e.type; });
  count("edges", all.length);
  if (!all.length) { fill("edges", [empty("The schematic draws no edges yet.")]); return; }
  var list = el("ul", { class: "plain" }, all.map(function (e, n) {
    var b = el("button", { type: "button", class: "card" + (played.edge === n ? " doing" : ""), text: edgeWords(e) });
    b.addEventListener("click", function () { played = { edge: n, sample: 0 }; showEdges(); });
    return el("li", {}, [b]);
  }));
  var kids = [typed.length ? null : empty("No edge names a global type yet."), list];
  if (played.edge !== null && all[played.edge]) kids = kids.concat(edgeView(all[played.edge]));
  fill("edges", kids);
}
