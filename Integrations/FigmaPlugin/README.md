# Fontwell Connector for Figma

A small, original Figma plug-in that finds fonts the current file uses but Figma can't find, and
hands their family/style names to the Fontwell app on this Mac through a `fontwell://` link.

- It **never modifies** your document and **never uses the network** (`networkAccess: none`).
- Fontwell validates every request (size, length and character checks) and always shows its
  Missing Fonts sheet — or applies Silent Mode rules you enabled — before activating anything.
- Nothing is published; the plug-in runs from this folder as a development plug-in.

## Install (local, one time)

1. Open the **Figma desktop app** and any design file.
2. Choose **Plugins › Development › Import plugin from manifest…**
3. Select `Integrations/FigmaPlugin/manifest.json` from this repository (Fontwell's Settings ›
   Auto Activation › Figma › *Show Plug-in Folder* reveals it when it's bundled with the app).

No build step is needed: `code.js` and `ui.html` are plain JavaScript/HTML with no dependencies.

## Use

1. **Plugins › Development › Fontwell Connector › Find Missing Fonts…**
2. Review the list and click **Open in Fontwell**.
3. In Fontwell, confirm the matches in the Missing Fonts sheet and click **Activate**.
4. Reopen the file (or run **Check Again**) so Figma picks up the newly activated fonts.

## Link format

```
fontwell://missing-fonts?app=Figma&document=<name>&fonts=<base64url(JSON)>
JSON: [{"family": "Inter", "style": "Bold"}, …]   (max 500 entries, names ≤ 256 characters)
```
