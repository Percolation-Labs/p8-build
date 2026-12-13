"use strict";
// The page starts here, once every other script has been read.
function start() {
  index();
  document.title = D.project.name + " · P8 Build";
  document.getElementById("title").textContent = D.project.name;
  document.getElementById("stamp").textContent = "Data built " + D.generated.replace("T", " ").replace("Z", " UTC") + " from commit " + (D.commit || "unknown") +
    (D.project.status ? ". Schematic: " + D.project.status + "." : ".");
  fill("key", ["open", "doing", "done"].map(chip).concat([el("span", { class: "soft", text: "Dashed: no card, or parked." }),
    el("span", {}, [el("i", { class: "swatch" }), "uses"]), el("span", {}, [el("i", { class: "swatch by" }), "used by"]),
    el("span", { class: "soft", text: "An arrow means: may import the interface of. Aspects are open to every module and have no arrows." })]));
  draw(); board(); build(); trunk(); faults(); agents(); clauses(); events(); settings(); startReplay(); showEdges(); follow(); watch();
  var timer = null;
  var drawnAt = window.innerWidth; // a phone fires resize when its bars hide; only a new width needs a new drawing
  window.addEventListener("resize", function () {
    if (window.innerWidth === drawnAt) return;
    drawnAt = window.innerWidth; clearTimeout(timer); timer = setTimeout(draw, 120);
  });
}

if (D) start();
else fill("main", [el("section", {}, [el("p", { text: "No data. This page reads data.js from its own folder. Run p8b site, or p8b build, to write it." })])]);
