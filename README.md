# HammerLink

**Your character, exported.**<br>_Paste it into your AI agent and watch it finally understand your bags._

[![Retail](https://img.shields.io/badge/retail-supported-4c9a7a?style=flat-square)](https://www.curseforge.com/wow/addons/hammerlink) [![WoW Forever](https://img.shields.io/badge/wow%20forever-supported-4c9a7a?style=flat-square)](https://www.curseforge.com/wow/addons/hammerlink) [![Release](https://img.shields.io/github/v/release/consecrated-hammer/HammerLink?style=flat-square&color=4c9a7a&label=release)](https://github.com/consecrated-hammer/HammerLink/releases) [![License](https://img.shields.io/badge/license-GPL--3.0-4c9a7a?style=flat-square)](https://github.com/consecrated-hammer/HammerLink/blob/main/LICENSE.txt)

[![Discord](https://img.shields.io/badge/discord-join-5865F2?style=flat-square&logo=discord&logoColor=white)](https://discord.gg/z3xKxRygDc) [![GitHub](https://img.shields.io/badge/github-source-6e7681?style=flat-square&logo=github&logoColor=white)](https://github.com/consecrated-hammer/HammerLink) [![Buy Me a Coffee](https://img.shields.io/badge/buy%20me%20a%20coffee-support-FFDD00?style=flat-square&logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/consecratedhammer)

Questions, bugs or ideas? Come say hi on the [Consecrated Hammer Discord](https://discord.gg/z3xKxRygDc). Bug reports go in `#bug-reports`, or you can open a [GitHub issue](https://github.com/consecrated-hammer/HammerLink/issues).

---

HammerLink exports your character's live data from the game, either as a readable report you can paste straight into ChatGPT, Claude or another AI, or as a compact `HL1:` snapshot for tools that import it. It reads what the game knows right now, including things the Blizzard armory API doesn't show or only updates much later.

![The export window, where you choose a format and what to include](.github/images/export-window.png)

## What it does

- **Two formats.** The Readable report is structured Markdown with names, IDs and clearly labelled gaps. The `HL1:` snapshot is compact and versioned for importers.
- **Pick what goes in.** The export chooser shows a live count for each category and the total size. Your picks and format are remembered, and big reports get a size warning (it never blocks the export).
- **Honest about gaps.** The report keeps "you left it out", "the game didn't provide it" and "there's nothing there" separate, so an unopened profession isn't read as having no recipes.
- **You control sharing.** HammerLink makes no network requests. Copy an export yourself or use your own file sync with automated exports.

## Getting started

Install, then left-click the minimap button or type `/hl export` to open the export chooser. Right-click the icon for a small menu: settings, Export and the export format. If you'd rather right-click went straight to settings, change Minimap right-click on Visibility. The search box at the top of settings finds any setting by name. Open **Export** in settings for the saved format, **Open export chooser**,
export-window opacity and **Reset category defaults**. The format is shared
with the chooser and minimap menu; the last choice is remembered.

In the chooser, start with **Readable report** for reading or an AI chat.
Choose **Import code** for an importer that accepts `HL1:`. Data
choices are grouped as equipment/storage, character/abilities and
progression/collections. Character identity always accompanies the selected
data. **Enable all** includes achievements and quest history;
**Category defaults** puts both back off and enables the other supported
categories. Both keep format, opacity, achievement scope and saved observations.

Achievement controls scroll into view after enabling the category. The category picker
shows names and ancestor paths, searches names and hidden IDs, and includes everything inside a selected category. Current expansion uses your explicit category selection.
**Refresh data** retries or captures again; storage still needs its game window
opened to collect a new observation. Generate waits for selected collectors,
then opens the copy window. Generate blocking reasons and Enable all confirmation appear in the chooser. **Back to choices** returns to the chooser for another
capture; **Settings** returns to the Export page. Closing cancels chooser jobs.
Export windows use HammerCore's Window scale when opened.

**Theme**, at the bottom of the settings window, has twelve looks to choose from, or **Random**. On WoW Forever it starts matched to your race.

The compact-code copy window selects the full export automatically. Click the
text to select it again, then press Ctrl+C. The field is read-only so an
accidental keypress can't change the code. Large exports show a labelled
preview while Ctrl+C still copies the complete export.

## Automated exports

Open **Export > Automated Exports** in HammerLink settings to opt in. Choose
the categories and select **Import code**, **Readable report**, or **Both**.
These choices are separate from manual exports, and Retail and WoW Forever each
keep their own. Use **Copy latest report** to copy the most recent readable
report for the character you're playing.

HammerLink prepares exports during play. WoW writes the most recent completed
export to `WTF/Account/<account>/SavedVariables/HammerLink_Exports.lua` on reload
or logout. The included **HammerLink Exports** companion provides that file.
With the companion disabled, exports are saved in `HammerLink.lua`. To import
automatically into an external service, point your file sync and importer at
the `HL1:` code in SavedVariables.

## Commands

| Command | What it does |
| --- | --- |
| `/hammerlink` or `/hl` | Open settings |
| `/hammerlink export` or `/hl export` | Open the export chooser |

Every Consecrated Hammer addon also has `help`, `version`, `about`, `debug`, `startup`, `minimap`, `reset settings` and `quiz`. HammerLink's `debug` report covers the addon and client only, never your character or export contents.

## What it can export

| Category | What's in it |
| --- | --- |
| Character | Name, realm, class, spec and item level at capture time |
| Equipped gear | Item links, including modifiers |
| Bag items | Every occupied backpack, bag and reagent bag slot, with stack size, quality, binding, item level, gems and stats where available |
| Character bank | Saved bank contents, including bank bags or tabs and legacy reagent storage where supported |
| Warband Bank | Saved account-bank contents, labelled as shared account storage |
| Guild bank | Saved contents of viewable tabs, labelled as shared guild storage |
| Void storage | Saved contents on clients that still provide it |
| Current spellbook | Spell IDs, skill lines, passive and off-spec flags, and flyouts |
| Active talents | The talent import string when available. WoW Forever falls back to the active talent group's ranks. |
| Great Vault | Activities, thresholds, progress, tiers and generated rewards |
| Currency caps and currencies | Current amounts, plus weekly and seasonal cap progress |
| Current reputations | Visible faction standings and progress |
| Housing decor | Owned decor, with stored, placed and redeemable counts |
| Current quest log | Objective progress, quest types, timers and map waypoints |
| Quest history | Every completed quest ID reported by this client, with names where available |
| Learned recipes and techniques | Recipes, gathering techniques and bonuses, once you've opened that profession's window. Current skill levels don't need it open, and carry their own capture time |
| Achievements | Explicit complete/incomplete states, dates, category IDs and criteria progress |

On WoW Forever, the Great Vault, Housing decor and currency categories aren't offered because Forever doesn't have them, and spec and item level are left out of the character details. The talent string is included when the client provides one.

## Stored items

Open your bank, let its contents load, then reopen `/hl export`. For the guild
bank, allow the viewable tabs to load, including when using a combined view.
HammerLink saves those observations per
character and keeps Retail and Forever separate. Each storage category starts
enabled and can be unticked in the chooser. Both output formats retain item
IDs, quantities, locations, available names and links, capture times and
coverage flags. Items whose names haven't loaded still keep their IDs.

These are saved observations. Shared storage can change while you're away;
missing items and unvisited tabs stay unknown. Older tab observations keep
their own timestamps when a tab cannot refresh, and guild visibility doesn't
imply permission to withdraw. Retail's former void storage and reagent bank
contents are part of the character bank. A separate void-storage choice only
appears when the client provides its API.

See the [storage contract](docs/storage.md) for client compatibility and checks.

## Quest history

Tick **Quest history** in the export chooser to include completed quest flags
alongside your current quest log. Automated exports have their own **Quest
history** choice, which starts out matching this one. It's off by default and
collects across frames, with progress and cancellation. Missing names never
discard quest IDs. Large exports fall back to IDs and completion status so the
history stays intact.

This is the client's current completion record, including any hidden,
alternate or resettable quest flags it exposes. It cannot reconstruct
completion dates or repeatable turn-in counts, and absent IDs remain unknown.
See the [quest history contract](https://github.com/consecrated-hammer/HammerLink/blob/main/docs/quest-history.md)
for coverage and client checks.

## Achievement planning

Tick **Achievements** in the export chooser. It starts with **All achievements**,
including incomplete achievements and criteria. Your saved scope is kept.
You can also choose Dungeons & Raids, incomplete only, selected categories,
or current expansion. For current expansion, choose that client's expansion categories;
HammerLink records your exact selection rather than guessing an expansion.

The export includes account and character completion separately, dates where
available, criterion progress, active filters, counts and any failed reads or
truncation. The Readable report puts each achievement on one line under its
category and lists criteria only for unfinished ones. The `HL1:` code also keeps
raw criterion IDs and flags. **An achievement missing from an export is
unknown, never evidence that it is completed.** Hidden achievements may not be
enumerable. HammerLink does not classify soloability or group requirements.

## The HL1 format

`HL1:` snapshots are UTF-8 JSON, compressed with LibDeflate and encoded with LibDeflate's copy-paste-safe alphabet. They aren't Base64 and they aren't encrypted. To read one yourself:

1. Remove the `HL1:` prefix.
2. Decode the rest with LibDeflate `DecodeForPrint`.
3. Inflate it with `DecompressDeflate`.
4. Parse the resulting JSON.

## Limits

- **Only what the game shows.** Professions only appear after you've opened their window, and anything the client hides stays out.
- **Check before sharing.** Both formats are plain character data. Have a look before posting one anywhere public.

## Licence

GPL v3, see [LICENSE.txt](https://github.com/consecrated-hammer/HammerLink/blob/main/LICENSE.txt). The embedded LibStub (public domain) and LibDeflate (zlib) keep their own notices in `Libs/`.

## Artwork

- `Textures/HammerLink-curseforge-400.png` is the 400×400 project icon for CurseForge.
- `Textures/HammerLinkMain.tga` is the 128×128 addon-list icon.
- `Textures/HammerLinkClean.tga` is the 128×128 transparent minimap icon.

## Development

Use the current HammerCore staging helper for development builds; see
[DEVELOPMENT.md](DEVELOPMENT.md). CI parses every Lua file with Lua 5.1, runs
all `tests/*_test.lua` suites and checks both TOCs and the HammerCore pin.

Tagged releases are packaged by GitHub Actions and published to GitHub Releases
and [CurseForge project 1656375](https://www.curseforge.com/projects/1656375).
Stable tags use `vX.Y.Z`; `-alpha` and `-beta` suffixes select the matching
CurseForge release channel. The numeric tag version must match
`HammerLink.toc`, and its release date must match the changelog heading.

Embedded libraries: LibStub (public domain) and a private fork of LibDeflate 1.0.2 (zlib); their notices remain in `Libs/`. HammerLink adds per-call checkpoints to compression and printable encoding, without changing the HL1 wire format. Compact generation uses level-3 compression across frames, shows its phase and percentage, and can be cancelled by closing the chooser. With achievements enabled, allow about a minute for generation.
