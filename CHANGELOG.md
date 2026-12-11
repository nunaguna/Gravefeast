# Changelog

## 1.04 - 2026-12-11

- Full meal history. Every meal is kept, with no cap. The old Recent tab is now the History tab, 50 meals a page, newest first.
- Each meal now records the victim's level at the time you ate them, for players and NPCs, plus your own level.
- Player meals also record the victim's guild. NPC meals note elite, rare and boss corpses.
- Times now include seconds, and the subzone is saved with the zone.
- New `/gf export` opens your history as CSV to copy into a spreadsheet. `/gf export 2026-12-11` limits it to one day, handy for scoring a PvP event.
- New `/gf history 2026-12-11` prints one day's meals to chat.
- Your last 25 meals from 1.03 move into the history automatically. They keep their time, zone and note, but have no levels, since 1.03 did not save them.
- `/gf reset confirm` now keeps your "Ask after meals" setting.

## 1.03 - 2026-12-10

- After each meal, a small prompt asks how it tasted, so you can write a note without opening the ledger.
- The prompt never takes over your keyboard. Click into it to type, press Enter to save, or ignore it and it fades after 25 seconds.
- Turn it off with the "Ask after meals" checkbox or `/gf ask`.

## 1.02 - 2026-12-10

First public release.

- Added tasting notes. Write how your last meal tasted in the window, or with `/gf note <text>`.
- Notes show up on the Recent and Players tabs.

## 1.01 - 2026-12-09

- Added the ledger window, with Summary, Players, NPCs, Recent and All chars tabs.
- Players are now logged by name, with race, class, level, faction, times eaten, and the last date and zone.
- Added checkboxes in the window for chat messages and the on-screen counter.
- Right-click the on-screen counter to open the ledger.
- Recent meals list raised from 15 to 25.

## 1.00 - 2026-12-09

- First build. Logs each Cannibalize: players by race, NPCs by creature type and name.
- Each corpse counts once. Going back to the same body counts as a second bite.
- Totals for each character and across all characters.
- On-screen counter and chat commands.
