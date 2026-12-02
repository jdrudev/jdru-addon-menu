<p align="center"><img src="assets/logo.svg" alt="Jdru Addon Menu" width="420"></p>

# Jdru Addon Menu

Simple addon menu, because I hate the other ones.

Moves your addon buttons off the minimap and into one tidy list, opened from a
single button on the minimap's edge. For **WoW: Forever**.

## Install

Get it from [CurseForge](https://www.curseforge.com/wow/addons/jdru-addon-menu).

To install it by hand, download the zip from
[GitHub releases](https://github.com/jdrudev/jdru-addon-menu/releases) and copy
the `JdruAddonMenu` folder into:

```
World of Warcraft\_forever_\Interface\AddOns\
```

## Using the list

- **Open or close it:** left-click the minimap button. Escape also closes it.
- **Use an addon:** left-click or right-click its name, just as you would its
  minimap button. Hover over it to see its tooltip.
- **Favourites:** hover over an addon and click the star to move it to the top.
  Click the star again to remove it. Once you have two or more, drag the three
  lines beside the star to reorder them.
- **Jdru addons** have a small copper coin before their icon.
- **Resize:** drag the handle on the edge of the list. If your addons don't fit,
  the list adds more columns. Very short lists don't have a handle.

The list closes by itself once you move the mouse away. You can change how long
that takes, or turn it off, in the options panel.

## Options

**Right-click the minimap button** to:

- unpin it, so you can drag it anywhere, or pin it in place
- open the list downwards or upwards
- reset the button's position
- choose which addons are in the list (**Buttons in menu**). Untick one to put
  its button back on the minimap.

For auto-close settings and a rescan button, go to
**Options > AddOns > Jdru Addon Menu** or type `/addonmenu`.

## Commands

Use `/addonmenu` or the shorter `/amenu`.

| Command | What it does |
|---|---|
| `/addonmenu` | Opens the options panel |
| `/addonmenu pin` | Locks the minimap button in place |
| `/addonmenu unpin` | Lets you drag the minimap button |
| `/addonmenu up` | Opens the list upwards |
| `/addonmenu down` | Opens the list downwards |
| `/addonmenu reset` | Moves the minimap button back to its default spot |
| `/addonmenu rescan` | Looks for new addon buttons |

## Is an addon missing?

- Try `/addonmenu rescan`.
- Check that it's ticked under **Buttons in menu**.
- Check that its minimap button isn't turned off in that addon's own settings.

Most addon buttons are picked up automatically, but a few unusual ones may not
be. The game's own buttons, such as mail, tracking and the calendar, stay on the
minimap.

## Links

- [CurseForge](https://www.curseforge.com/wow/addons/jdru-addon-menu)
- [GitHub](https://github.com/jdrudev/jdru-addon-menu)
- [Report a problem](https://github.com/jdrudev/jdru-addon-menu/issues)
