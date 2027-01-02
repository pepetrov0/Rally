# Rally

*Raid buff assignments for all classes — PallyPower-style, but simple*

![WoW WotLK 3.3.5a](https://img.shields.io/badge/WoW-Wrath%20of%20the%20Lich%20King%203.3.5a-9b1c1c?style=flat-square)
![Version](https://img.shields.io/badge/version-1.7.10-blue?style=flat-square)

[Features](#features) • [Installation](#installation) • [Usage](#usage) • [How buffing works](#how-buffing-works) • [PallyPower integration](#pallypower-integration)

A lightweight buff-assignment and one-button buffing addon for World of Warcraft: Wrath of the Lich King (3.3.5a). Plan the paladin blessings and warrior shouts in a compact grid, sync them across the raid, then single left-click to buff — Rally walks the raid, finds whoever is missing an assigned buff, and casts it. The button stays on screen and shows how many buffs are still missing.

## Features

- 🎯 **One-button buffing** — an always-visible button that shows the missing-buff count and casts the next buff; dead, offline and out-of-range raiders are ignored until they qualify again
- ⏳ **Timer and refresh** — the button shows the lowest time left on your buffs (green, red under 10% of the duration), also in combat; with nobody missing, every click recasts the buff that runs out first
- 👥 **Raider list on hover** — hovering the button lists everyone scanned with a timer on the right, or `missing`, `DEAD`, `OFF`, `OOR`
- 📜 **Scrolls, drums, runescrolls** — once your class buffs are up, the button uses the ones in your bags when someone in range lacks the equivalent buff (single-target scrolls only in groups of 10 or fewer)
- ⚰️ **Resurrections first** — paladins, priests, shamans and druids get "N dead!" on the button before any buff; click to resurrect a random dead raider in range, and if the cast fails the next one is tried
- 📊 **Buff bar** — moved to its own addon, [Kings-n-Things](../KingsNThings), which follows Rally's assignments when both are loaded
- 🛡️ **Only paladins and warriors need planning** — blessings per target class for paladins, raid-wide shout rows for warriors; druids cast Wild + Thorns on everyone; every other buffer class casts its standard buff automatically
- 🔄 **Live raid sync** — assignments broadcast over addon messages; only the raid leader or an assistant can edit them
- 🤝 **PallyPower bridge** — shares the paladin grid with PallyPower users, in both directions
- 🧪 **Reagent-aware** — casts greater blessings when reagents are available, falls back to the single-target version when they're not
- ⏱️ **Fresh-buff awareness** — buffs with less than 60 seconds remaining count as missing, so you rebuff ahead of the fall-off
- 🎨 **Native look, ElvUI compatible** — character-window borders and action-bar slots by default; ElvUI's skin when it is installed (no hard dependency)

## Installation

1. Copy the `Rally` folder to your `Interface/AddOns` directory.
2. Make sure the addon is enabled in the character selection screen's addon list.
3. (Optional) Install [ElvUI](https://www.curseforge.com/wow/addons/elvui) — Rally picks it up automatically.

## Usage

### Slash commands

| Command | Action |
|---|---|
| `/rally` | Toggle the assignment window |
| `/rally auto` | Auto-assign blessings to every paladin and shouts to warriors (leader/assistant only) |
| `/rally reset` | Clear all assignments |
| `/rally log` | Log every sync addon message (RALLY and PallyPower, sent and received) to the chat window |
| `/rally debug` | Preview the window and cast button with a fake raid |

> [!TIP]
> Run `/rally debug` anywhere — even solo in a city — to try the full UI. It uses a throwaway fake raid and never touches your real assignments.

### The cast button

An always-visible secure button that states the buff state right on it:

- **Left-click** — cast the next missing buff (greater version first, lesser fallback without reagents); when nothing is missing, refresh the buff with the least time left, then the next lowest on each click
- **Hover** — the list above the button shows every scanned raider with their icon and a timer on the right (`missing` first, then least time left), or `DEAD`, `OFF` or `OOR`
- **Right-click** — toggle the assignment window
- **Shift-drag** — move the button (position is remembered)

The lowest time left on your buffs is shown at the right edge of the button, green and turning red under 10% of that buff's duration. It reads "All good." when everything is covered; otherwise it shows a "N missing!" count and its icon says which buff it would cast next. The list above the button shows who still needs what until then.

**In combat** the secure button can't change its target, so it is armed just before the pull with what needs no target choice: shouts and Horn of Winter, plus the group buffs (priest prayers, Gift of the Wild, Arcane Brilliance) when you have the reagents for five casts each. Paladins get the targeting cursor: click the button, then click the teammate; with several assigned blessings each click on the button switches to the next one (the button shows the one your next click gives). Whatever can't be armed waits until combat ends, and the list only shows what the armed button can cast. Thorns is only cast in groups of 10 or fewer.

### The assignment window

One row per paladin or warrior, one column per target class:

- **Click** a cell — cycle to the next blessing (paladins) or shout (warriors)
- **Shift-click** — set the whole paladin row at once (classes that gain nothing from the blessing get none); warrior rows are always set as a whole
- **Right-click** — paladins: a menu with **Clear**, **Clear All** (whole row) and one submenu per blessing: the class, **All** (whole row), or tick single players as exceptions; warriors: cycle to the previous shout
- **Hover** — tooltip showing the exact spells the cell casts

**Exceptions** give single players the normal (10 min) blessing instead of the class one; a gold dot marks such cells and the tooltip lists them. Assigning the class or the whole row removes them. They sync between Rally users, not to PallyPower.

A player running neither Rally nor PallyPower cannot receive assignments, so their row shows **Missing Rally or Pally power.** in place of the cells instead of stale saved squares.

## How buffing works

Paladins get blessing assignments and warriors raid-wide shout assignments through the window. Everyone else needs no planning — their standard buffs are presumed:

| Class | Casts |
|---|---|
| Paladin | Assigned blessings (Kings / Might / Wisdom / Sanctuary) |
| Priest | Prayer of Fortitude, Prayer of Spirit, Prayer of Shadow Protection |
| Druid | Gift of the Wild and Thorns (both, on everyone) |
| Mage | Arcane Brilliance |
| Warrior | Assigned shout (Battle Shout / Commanding Shout); alternating shouts by raid position until assigned |
| Death Knight | Horn of Winter |

### Scrolls, drums and runescrolls

When none of your class buffs is missing (classes without buffs get here at once), Rally looks for scrolls in your bags and offers one per click, using the highest rank your level allows. It only does this out of combat, and uses scrolls only in groups of 10 or fewer. Each use consumes a scroll.

| Scroll of | Used on | Not used on someone who already has |
|---|---|---|
| Stamina | everyone | Power Word: Fortitude, Prayer of Fortitude |
| Intellect | all but warriors, rogues, death knights | Arcane Intellect / Brilliance, Dalaran Intellect / Brilliance, Fel Intelligence |
| Spirit | all but warriors, rogues, death knights | Divine Spirit, Prayer of Spirit, Fel Intelligence |
| Strength | all but priests, mages, warlocks | Horn of Winter, Strength of Earth |
| Agility | all but priests, mages, warlocks | Horn of Winter, Strength of Earth |
| Protection | everyone | Mark / Gift of the Wild, Devotion Aura |

A scroll is also skipped on anyone who already has that scroll's effect.

Drums and runescrolls cover the whole group and are checked first for each raider, in groups of any size:

| Item | Not used for someone who already has |
|---|---|
| Drums of Forgotten Kings | Blessing of Kings |
| Drums of the Wild | Mark / Gift of the Wild |
| Runescroll of Fortitude | Power Word: Fortitude, Prayer of Fortitude |

A class is only listed for, and buffed with, what it gains from, even when assigned otherwise (the window also never offers or shows such a blessing):

| Buffs | Skipped on |
|---|---|
| Wisdom, Divine Spirit, Arcane Intellect | warriors, rogues, death knights |
| Might, Battle Shout, Horn of Winter | priests, mages, warlocks |

Assignments and the button position are stored in `RallyDB` (account-wide) and shared raid-wide over addon communication. Officers broadcast their edits; everyone receives them.

## PallyPower integration

The bundled `Sync.lua` bridges Rally and [PallyPower](https://www.wowace.com/projects/pally-power) users in the same raid, so both sides see the same paladin grid:

- Assignments made **in PallyPower** appear in your `/rally` window and drive your buff button.
- Assignments made **in Rally** (cell clicks, `/rally auto`, `/rally reset`) are re-broadcast as PallyPower messages.
- Rally announces itself as a paladin (with your Rally assignments as its blessings) and answers PallyPower's "announce yourselves" request.
- Warrior shouts have no PallyPower equivalent, so that part of a Rally grid stays local.

> [!NOTE]
> `Sync.lua` owns all of Rally's addon-message traffic: Rally's own protocol (paladin and warrior rows) plus the PallyPower bridge. It talks to Rally.lua through a small interface on the `Rally` table, runs a paced outgoing queue for both protocols, and stays silent while `/rally debug` is active. Deleting the file turns all syncing off — Rally keeps working locally (also for offline play).

## License

[MIT](LICENSE)
