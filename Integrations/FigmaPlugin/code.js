// Fontwell Connector for Figma — scans the current file for fonts Figma can't find and hands the
// names to the Fontwell app on this Mac. It never modifies the document and never uses the network.
"use strict";

const MAX_FONTS = 500;

async function collectMissingFonts() {
  await figma.loadAllPagesAsync();
  const available = await figma.listAvailableFontsAsync();
  const availableKeys = new Set(available.map((f) => f.fontName.family + "\u0000" + f.fontName.style));
  const used = new Map();
  const textNodes = figma.root.findAllWithCriteria({ types: ["TEXT"] });
  for (const node of textNodes) {
    let names = [];
    if (node.fontName === figma.mixed) {
      try { names = node.getRangeAllFontNames(0, node.characters.length); } catch (e) { names = []; }
    } else {
      names = [node.fontName];
    }
    for (const name of names) {
      const key = name.family + "\u0000" + name.style;
      if (!used.has(key)) used.set(key, { family: name.family, style: name.style, count: 0, missing: !availableKeys.has(key) || node.hasMissingFont === true });
      used.get(key).count += 1;
    }
  }
  return Array.from(used.values()).filter((f) => f.missing).slice(0, MAX_FONTS);
}

function base64url(text) {
  // UTF-8 safe base64url encoding without external dependencies.
  const bytes = unescape(encodeURIComponent(text));
  const chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
  let out = "";
  for (let i = 0; i < bytes.length; i += 3) {
    const a = bytes.charCodeAt(i), b = bytes.charCodeAt(i + 1), c = bytes.charCodeAt(i + 2);
    const n = (a << 16) | ((b || 0) << 8) | (c || 0);
    out += chars[(n >> 18) & 63] + chars[(n >> 12) & 63];
    if (i + 1 < bytes.length) out += chars[(n >> 6) & 63];
    if (i + 2 < bytes.length) out += chars[n & 63];
  }
  return out;
}

function fontwellLink(fonts) {
  const payload = base64url(JSON.stringify(fonts.map((f) => ({ family: f.family, style: f.style }))));
  const documentName = encodeURIComponent(figma.root.name || "Figma file");
  return "fontwell://missing-fonts?app=Figma&document=" + documentName + "&fonts=" + payload;
}

figma.showUI(__html__, { width: 360, height: 420, themeColors: true });

async function scan() {
  figma.ui.postMessage({ type: "scanning" });
  try {
    const fonts = await collectMissingFonts();
    figma.ui.postMessage({ type: "result", fonts, link: fonts.length ? fontwellLink(fonts) : null, document: figma.root.name });
  } catch (error) {
    figma.ui.postMessage({ type: "error", message: String(error && error.message ? error.message : error) });
  }
}

figma.ui.onmessage = (message) => {
  if (message.type === "rescan") scan();
  if (message.type === "open" && typeof message.link === "string" && message.link.startsWith("fontwell://")) {
    figma.openExternal(message.link);
    figma.notify("Sent to Fontwell. After activating, reopen the file so Figma picks up the fonts.");
  }
  if (message.type === "close") figma.closePlugin();
};

scan();
