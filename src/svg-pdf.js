// Graphviz SVG -> vector PDF, in the browser (jsPDF + svg2pdf.js).
// The wasm Graphviz has no PDF output (no Cairo), so we convert its SVG.
// The libraries are loaded on first use, so they don't slow page start-up.
//
// jsPDF's built-in fonts only cover Latin-1, so characters such as `↦` would
// come out wrong. When the drawing has any such character, DejaVu Sans is
// embedded and used for all its text.

import dejavuUrl from "dejavu-fonts-ttf/ttf/DejaVuSans.ttf?url";
import dejavuBoldUrl from "dejavu-fonts-ttf/ttf/DejaVuSans-Bold.ttf?url";

const UNICODE_FONT = "DejaVuSans";
const beyondLatin1 = /[^\u0000-\u00ff]/;

async function fetchBase64(url) {
  const bytes = new Uint8Array(await (await fetch(url)).arrayBuffer());
  let s = "";
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(s);
}

let fontsPromise = null;
const loadFonts = () =>
  (fontsPromise ??= Promise.all([fetchBase64(dejavuUrl), fetchBase64(dejavuBoldUrl)]).catch((e) => {
    fontsPromise = null;
    throw e;
  }));

async function useUnicodeFont(doc, svg) {
  const [regular, bold] = await loadFonts();
  doc.addFileToVFS("DejaVuSans.ttf", regular);
  doc.addFileToVFS("DejaVuSans-Bold.ttf", bold);
  doc.addFont("DejaVuSans.ttf", UNICODE_FONT, "normal");
  doc.addFont("DejaVuSans.ttf", UNICODE_FONT, "italic");
  doc.addFont("DejaVuSans-Bold.ttf", UNICODE_FONT, "bold");
  doc.addFont("DejaVuSans-Bold.ttf", UNICODE_FONT, "bolditalic");
  for (const el of [svg, ...svg.querySelectorAll("[font-family]")]) el.setAttribute("font-family", UNICODE_FONT);
  for (const el of svg.querySelectorAll("text")) el.style.fontFamily = UNICODE_FONT;
}

// Size of a Graphviz SVG in pt (its width/height attributes, e.g. "123pt").
function sizeInPt(svg) {
  const pt = (v) => {
    const m = /^([\d.]+)\s*(pt|px)?$/.exec(v ?? "");
    if (!m) return NaN;
    return m[2] === "px" ? parseFloat(m[1]) * 0.75 : parseFloat(m[1]);
  };
  let w = pt(svg.getAttribute("width"));
  let h = pt(svg.getAttribute("height"));
  if (!(w > 0 && h > 0)) {
    const vb = svg.viewBox.baseVal;
    w = vb.width;
    h = vb.height;
  }
  return { w, h };
}

/** Convert SVG text to a PDF Blob whose page is the size of the drawing. */
export async function svgToPdf(svgText) {
  const [{ jsPDF }, { svg2pdf }] = await Promise.all([import("jspdf"), import("svg2pdf.js")]);
  const svg = new DOMParser().parseFromString(svgText, "image/svg+xml").documentElement;
  if (svg.nodeName !== "svg") throw new Error("not an SVG document");
  const { w, h } = sizeInPt(svg);
  // svg2pdf reads computed styles, so the SVG must be in the document while it runs.
  const holder = document.createElement("div");
  holder.style.cssText = "position:absolute;left:-100000px;top:0;visibility:hidden";
  holder.append(svg);
  document.body.append(holder);
  try {
    const doc = new jsPDF({ orientation: w > h ? "landscape" : "portrait", unit: "pt", format: [w, h], compress: true });
    if (beyondLatin1.test(svg.textContent)) await useUnicodeFont(doc, svg);
    await svg2pdf(svg, doc, { x: 0, y: 0, width: w, height: h });
    return doc.output("blob");
  } finally {
    holder.remove();
  }
}
