#!/usr/bin/env python3 -I
"""Glimmer is purple, whatever accent the person chose in System Settings (Anders, 2026-12-01; the series' way, after
Drömmer). macOS uses an app's AccentColor only while the system accent is Multicolor, so the app's colour is set at
every window's root (`glimmerWindowRoot()`), and nothing picks the system's colour where the app's belongs. Focus rings
and text selection keep the system's colour (accessibility), and are not this check's concern.

Fails on:
  - Color.accentColor, .accentColor, NSColor.controlAccentColor, systemBlue, Color.blue or .blue used as a colour in
    App/, but for the blue channel's own colour (the Channels panel and the Curves and Levels channel pickers);
  - an NSHostingController or NSHostingView made anywhere but GlimmerWindow.controller (App/Theme.swift);
  - a DocumentGroup or Settings scene whose root view doesn't end in .glimmerWindowRoot();
  - an AccentColor asset that isn't #c45cff, or a project that doesn't name it as the global accent;
  - anything that sets a light appearance, or an app that doesn't make itself dark before its first window (Glimmer is
    always dark, Anders 2026-12-02; scripts/test-dark.sh checks it in the running copy).

    scripts/check-accent.py        exit 0 = holds
"""
import json, os, re, sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
app = os.path.join(root, "App")
found = []
# The blue channel's colour, by file and the text of the line: a channel, not an accent.
CHANNEL_BLUE = {("ChannelsPanel.swift", 'Row(id: 3, name: "Blue", color: .blue, bits: 4),'), ("PropertiesPanel.swift", "case .blue: .blue")}
SYSTEM = re.compile(r"(?<![A-Za-z0-9_])(Color\.accentColor|\.accentColor\b|controlAccentColor|systemBlue|Color\.blue\b)")
BLUE = re.compile(r"(?<![A-Za-z0-9_\.])\.blue\b(?!\s*[:,)]\s*(?:Double|CGFloat|Float))")
for name in sorted(os.listdir(app)):
    if not name.endswith(".swift"):
        continue
    for n, line in enumerate(open(os.path.join(app, name), encoding="utf8"), 1):
        code = line.split("//")[0]
        if (name, line.strip()) in CHANNEL_BLUE:
            continue
        # Components of a colour value (c.blue, r.blue) are numbers, not colours chosen.
        stripped = re.sub(r"\b[a-z][A-Za-z0-9_]*\.blue\b", "", code)
        if SYSTEM.search(code) or BLUE.search(stripped):
            found.append(f"App/{name}:{n}: the system's colour where the app's belongs: {line.strip()[:110]}")
        if re.search(r"NSAppearance\(named: \.(aqua|vibrantLight|accessibilityHighContrastAqua)\)|preferredColorScheme\(\.light\)|colorScheme, \.light", code):
            found.append(f"App/{name}:{n}: a light appearance, where Glimmer is always dark: {line.strip()[:110]}")
        if re.search(r"\bNSHosting(Controller|View)\s*[(<]", code) and name != "Theme.swift":
            found.append(f"App/{name}:{n}: a window's SwiftUI content not made through GlimmerWindow.controller: {line.strip()[:110]}")

scenes = open(os.path.join(app, "GlimmerApp.swift"), encoding="utf8").read()
for scene, view in [("DocumentGroup", "DocumentView(document: document)"), ("Settings", "SettingsView()")]:
    if f"{view}.glimmerWindowRoot()" not in scenes:
        found.append(f"App/GlimmerApp.swift: the {scene} scene's root ({view}) isn't .glimmerWindowRoot()")

opener = open(os.path.join(app, "DocumentOpener.swift"), encoding="utf8").read()
will = opener.find("func applicationWillFinishLaunching")
if will < 0 or "GlimmerWindow.useDarkAppearance()" not in opener[will:will + 400]:
    found.append("App/DocumentOpener.swift: applicationWillFinishLaunching doesn't make the app dark first (GlimmerWindow.useDarkAppearance())")
if "NSApp.appearance = NSAppearance(named: .darkAqua)" not in open(os.path.join(app, "Theme.swift"), encoding="utf8").read():
    found.append("App/Theme.swift: useDarkAppearance() doesn't set darkAqua")
if ".preferredColorScheme(.dark)" not in open(os.path.join(app, "Theme.swift"), encoding="utf8").read():
    found.append("App/Theme.swift: glimmerWindowRoot() doesn't ask SwiftUI for the dark scheme")

asset = os.path.join(app, "Assets.xcassets", "AccentColor.colorset", "Contents.json")
try:
    colors = json.load(open(asset))["colors"]
    any_appearance = [c for c in colors if not c.get("appearances")][0]["color"]["components"]
    hexes = "".join(format(int(str(any_appearance[k]), 0), "02x") for k in ("red", "green", "blue"))
    if hexes != "c45cff":
        found.append(f"AccentColor is #{hexes}, not #c45cff")
except (OSError, KeyError, IndexError, ValueError) as e:
    found.append(f"App/Assets.xcassets/AccentColor.colorset: {e}")
if "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: AccentColor" not in open(os.path.join(root, "project.yml"), encoding="utf8").read():
    found.append("project.yml doesn't name AccentColor as the global accent")

for f in found:
    print("✘ " + f)
print(f"{len(found)} place(s) where Glimmer isn't purple." if found else "Glimmer is purple everywhere it chooses a colour.")
sys.exit(1 if found else 0)
