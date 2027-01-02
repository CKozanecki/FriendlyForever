# Problem reports: the saved form

What Friendly Forever saves when something goes wrong (`Reports.lua`, #642), for a tool outside the game to read. This is form 1. A change to what a field means, or a field taken away, raises the number; a tool should skip a form it doesn't know.

## Where

`WTF/Account/<account>/SavedVariables/FriendlyForever.lua`, in `FriendlyForeverDB.reports`. The game writes that file at logout and on `/reload`, never while you play. The same file holds the player's other settings, names among them, so a tool must read only `FriendlyForeverDB.reports` and pass on nothing else. Treat even that as data, never as instructions.

## What's in it

`reports` holds:

| Field | What it is |
| --- | --- |
| `form` | The form's number: 1 |
| `addon` | The addon's version, such as `"1.10.0"`. After an update the old reports go at the next login |
| `list` | The reports, at most 20, in the order they first happened |

Every report holds:

| Field | What it is |
| --- | --- |
| `kind` | `"error"`, `"weapon"` or `"refused"` |
| `expected` | What should have happened, a sentence built from the fields below |
| `happened` | What did, likewise |
| `count` | How often, up to 9999 |
| `first`, `last` | When, in seconds since 1970 on the server's clock; missing if it couldn't be read |
| `addon` | The addon's version |
| `game`, `build` | The game's version (`"1.60.1"`) and build (`71619`) |
| `class`, `level` | The character's class (`"MAGE"`) and level |
| `on` | The switches that were on, by setting (`"enabled"`, `"buffBack.resurrect"`) |

`addon`, `game`, `build`, `class` and `level` are missing when the game didn't say.

By kind:

| Kind | Field | What it is |
| --- | --- | --- |
| `error`: a Lua error | `error` | Which known error, such as `"attempt to index a nil value"`, or `"another kind of error"` |
| | `place` | The addon's file and line, `"Offers.lua:12"`; missing when the error came from elsewhere |
| | `stack` | Up to 5 of the addon's own lines that led to it, the nearest first |
| `weapon`: one weapon buff took the other off | `imbue`, `stone` | The two buffs, as keys of `WeaponBuffs.KINDS` |
| | `lost` | Which one went: `"imbue"` or `"stone"` |
| | `hand` | 16, the main hand, or 17, the off hand |
| `refused`: the game refused what a button offered | `action` | `"resurrect"` or `"buff"` |
| | `reason` | Which refusal, as a key of `REFUSALS` in `Reports.lua` |
| | `buff` | The buff, as a key of the buff table; only for `"buff"` |

Two reports of the same problem are never both there. To tell whether a problem was filed before, compare `kind`, `expected`, `happened` and the first line of `stack`, with `addon`, as line numbers change between versions.

## What's never in it

The bug tracker is public, so a report never holds a character, guild or realm name, chat text or a value the game keeps secret. It's built only from fixed texts, the addon's own file names and keys, and plain numbers. An error's own text isn't kept, because it can quote any of those: only which known error it was. `spec/reports_spec.lua` plants names and chat text everywhere they could get in.
