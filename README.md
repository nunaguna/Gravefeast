# Gravefeast

A WoW Forever addon for Forsaken players who like to keep track of what they eat.

Each time you use Cannibalize, Gravefeast writes the corpse into your ledger. Players go in by name, race and class. NPCs go in by creature type and name. You also get a list of your most eaten NPCs, a full history of every meal with the victim's level and yours at the time, and a spot to write down how each one tasted.

## Features

- **Corpse counter:** total corpses eaten, split into players, NPCs and unidentified
- **Players tab:** every player you have eaten, with race, class, level, faction, times eaten, last date and zone, and your tasting note
- **NPCs tab:** NPCs by creature type, plus your most eaten NPCs by name
- **History tab:** every meal you have ever logged, 50 to a page, with date and time, zone, the victim's level, guild (players) and rank (NPCs), your own level, and notes
- **Export:** copy your history as CSV for a spreadsheet, all of it or one day at a time, for PvP events and bragging rights
- **All chars tab:** totals across all your Forsaken characters
- **Tasting notes:** after each meal a small prompt asks how it tasted. Click it to type, or ignore it and it fades. You can also add notes from the window or from chat
- **One body, one count:** going back to the same corpse counts as a second bite, not a new kill
- **On-screen counter:** small and draggable. Hover it for a breakdown, right-click it to open the ledger

## Install

1. Download the latest release zip.
2. Unzip it into `World of Warcraft\_forever_\Interface\AddOns\`.
3. Check that the path is `AddOns\Gravefeast\Gravefeast.toc`, with no extra folder in between.
4. Restart the game, or type `/reload`.

## Commands

| Command | What it does |
|---|---|
| `/gf` | Open or close the ledger window |
| `/gf note <text>` | Add a tasting note to your last meal |
| `/gf chat` | Print your summary to chat |
| `/gf players` | Print the players you have eaten to chat |
| `/gf recent` | Print your last 25 meals to chat |
| `/gf history <date>` | Print one day's meals to chat, for example `/gf history 2026-12-11` |
| `/gf export [date]` | Open your history as CSV to copy out. Add a date for one day only |
| `/gf all` | Print totals across all characters |
| `/gf ask` | Turn the after-meal tasting prompt on or off |
| `/gf show` | Turn the on-screen counter on or off |
| `/gf quiet` | Turn the "Nom." chat messages on or off |
| `/gf reset` | Wipe this character's ledger, after you confirm |

`/gravefeast` works too.

## How it identifies the corpse

Cannibalize eats the nearest humanoid or undead corpse, but the game does not tell addons which corpse that was. Gravefeast works it out in this order:

1. Your target, if it is dead
2. Your mouseover, if it is dead
3. The last dead body you targeted or moused over in the past 60 seconds

**Click the corpse before you eat it** and the species will always be logged. If Gravefeast cannot tell which corpse it was, it counts the meal as "unidentified."

## What it does not do

- No network calls, no libraries and no dependencies
- No combat log parsing, which WoW Forever restricts anyway
- It only listens for your own Cannibalize cast and reads the corpse you are looking at

Your data is saved in `WTF\Account\<account>\SavedVariables\Gravefeast.lua`.

## Compatibility

- WoW Forever, interface 16001
- If a client patch changes the interface number, tick **Load out of date AddOns** on the character select screen until an update is out.
- Characters of other races can load it, but it only logs meals on Forsaken.

## Known limits

- Right after a fight, the game can hide some unit details from addons. When that happens, a player's name or race may be logged as "Unknown."
- NPCs do not have a race the game exposes, so they are logged by creature type (Humanoid or Undead) and by name.
- A level shows as "??" when the game hides it, as it does for skull-level targets.
- Meals logged before 1.04 have no levels, since earlier versions did not save them. Only the last 25 of those meals were kept, so older ones cannot be brought back.
- The history has no cap. Thousands of meals are fine. Your SavedVariables file grows by about 400 bytes a meal, so 10,000 meals is about 4 MB.

## Credits

Requested by [u/Present_Bird_3867](https://www.reddit.com/user/Present_Bird_3867) on r/wowaddons, who wanted a way to count the people their Forsaken has eaten. Thank you for the idea. Tasting notes were Pasta_Baron's idea.

I built Gravefeast with help from Claude. All of it is one readable Lua file, so please look through it before you install.

## Feedback

Open an issue for bugs or feature ideas. A screenshot of `/gf chat` or the error text helps a lot.
