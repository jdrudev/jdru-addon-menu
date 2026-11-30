<p align="center"><img src="assets/logo.svg" alt="jdru addon menu" width="420"></p>

# Jdru's Addon Menu

Simple addon menu, because I hate the other ones.

For **WoW: Forever** only (Interface 16001).

Moves every addon minimap button off the minimap. A single button sits on the
minimap edge instead. Click it and you get a list of addons: icon on the left,
name on the right (cut off at 30 characters), sorted A–Z. Favourites go at the
top, above a separator.

## Install

Install from CurseForge, or download the zip from a GitHub release and copy
the `JdruAddonMenu` folder into:

```
World of Warcraft\_forever_\Interface\AddOns\
```

The folder name may differ depending on your install. It's the folder that holds
the `Interface` folder for Forever.

## Usage

- **Left-click** the minimap button to open or close the list.
- In the list, **left-click** or **right-click** a row. It does the same as
  clicking that addon's own minimap button. Hovering shows that addon's tooltip.
- **Favourites:** hover a row and click the star on its right to move that addon
  to the top of the list. Click the star again to remove it. New favourites go
  last; drag the three lines beside the star to reorder them.
- **Resize:** drag the handle on the bottom edge of the list (top edge if it opens
  upwards). When the addons don't fit in that height, the list adds columns.
- **Right-click** the minimap button for options:
  - Pinned / unpinned (when unpinned, drag the button anywhere)
  - Open the list downwards or upwards
  - Reset position
  - **Buttons in menu**: untick an addon to put its button back on the minimap
- **Escape** closes the list.
- **Auto-close:** after you open the list it stays open for at least 3 seconds,
  then closes once the mouse has been away from it for 1.5 seconds. Both times,
  and auto-close itself, can be changed in the options.

Slash command: `/addonmenu` (or `/amenu`) followed by
`pin`, `unpin`, `up`, `down`, `reset` or `rescan`.

Every slash command is also in **Options > AddOns > Jdru's Addon Menu**:
a Pinned checkbox, Downwards / Upwards choice, and Reset position and
Rescan buttons. The auto-close settings are only there. Typing `/addonmenu` on
its own opens that panel.

## What gets collected

- All buttons made with LibDBIcon (most addons).
- Other named buttons attached directly to the minimap.

Blizzard's own buttons (mail, tracking, calendar, clock, zoom, expansion
button, addon compartment) are left alone. If an addon hides its own minimap
button in its settings, it is left out of the list too.

## Releasing (maintainer)

Releases are built and uploaded to CurseForge (project 1842819) by GitHub
Actions using the BigWigs packager, pinned to v2.7.0 so Interface 16001 is
tagged as WoW: Forever.

One-time setup: create an API token at CurseForge > My Account > API Tokens
and add it to this repo as the Actions secret `CF_API_KEY`.

To release, push a version tag:

```bash
git tag v1.0.0
git push origin v1.0.0
```

The tag becomes the addon version, a zip is uploaded to CurseForge, and the
same zip is attached to a GitHub release.
