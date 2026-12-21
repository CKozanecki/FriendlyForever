#!/usr/bin/env python3
"""Generate BuffTable.lua from Forever's extracted spell data (#209).

Run by a maintainer or a session, never by players, never in CI against
Blizzard, and never shipped (scripts/ is in .pkgmeta's ignore list).

    python3 scripts/gen_spell_table.py \
        --spells scripts/data/forever-spells-extended.json \
        --buffs scripts/spell-buffs.json \
        --levels scripts/data/forever-spell-levels.lua \
        --out BuffTable.lua

Inputs:
  --spells  the file `wow-cli casc sync-forever-spells` wrote (Osso/wow-ui-sim).
  --buffs   our buffs by spell NAME: which spells make up each buff.
  --levels  each rank's level, the file scripts/read_spell_levels.py wrote
            (#459). Every rank must have one: the button casts the highest
            rank a player's level allows (BuffData.CastFor).
Output:
  BuffTable.lua, a plain data table the addon loads. Written only when every
  check passes; on any problem the script prints why, exits non-zero and
  leaves the existing file untouched.

Everything in the spell data is untrusted: IDs must be whole numbers in a sane
range, names strings of bounded length, and no spell may appear twice. The
SpellMisc and SpellPower rows, read for the report only, are checked the same
way: whole numbers in range, or nothing is written.

The report also shows each rank's duration and warns of what may mean Forever
changed a spell (#380): a passive, a spell with no cost, ranks that last
differently, a toggle that runs out or a timed buff that doesn't, and rank
numbers with gaps (ranks the ID-selected extraction missed). Warnings never
change the table.
"""
import argparse
import hashlib
import json
import os
import re
import sys
import tempfile

FORMAT = 1
# Forever adds spells at IDs above a million (Water Walking's item effect,
# 1299351: owner, #350).
MAX_SPELL_ID = 10_000_000
MAX_NAME = 100
BUILD_RE = re.compile(r"^\d+\.\d+\.\d+\.\d+$")
KEY_RE = re.compile(r"^[a-z][a-z0-9]{0,31}$")
CLASS_RE = re.compile(r"^[A-Z]{3,12}$")
# selfCast: a self-buff (#44), cast on yourself only; toggle: one that stays on
# until switched (an Aspect, a paladin aura); defaultNever: "Never offer" until
# you choose (Righteous Fury); requestOnly: offered only to a player who asks
# for it in chat (#40), never by buff back or buff mode unasked (Water
# Walking, #350).
FLAGS = ("manaOnly", "selfCast", "water", "toggle", "defaultNever", "requestOnly")
# Flags that only a self-buff may carry.
SELF_ONLY_FLAGS = ("toggle", "defaultNever")
# What a request-only buff can't have: it is never cast on yourself, never
# held for water, never given to a group and has no buff mode rule.
NOT_FOR_REQUEST_ONLY = ("selfCast", "water", "groupCast", "defaultRule", "defaultClasses")
# Written to the table, after FLAGS: handListed is set by the generator, for
# a buff whose IDs are hand-listed (handIds), never by the definitions.
OUT_FLAGS = FLAGS + ("handListed",)
# SpellMisc's DurationIndex, by what it stands for, read from spells whose
# duration is known (docs/forever-facts.md, #380). Others are shown unknown.
NEVER_RUNS_OUT = 21
DURATIONS = {0: "no duration", 6: "10 minutes", 21: "never runs out", 25: "2 minutes", 30: "30 minutes", 42: "1 hour"}
# The ones of 10 minutes or less: a spell whose base duration is one of them
# is renewed with a minute left, whatever a Legacy perk makes it last (#397,
# #617). An index not known here is never short.
SHORT_DURATIONS = (6, 25)
# Attributes_0's passive bit (SPELL_ATTR0_PASSIVE).
PASSIVE = 0x40
# SpellMisc's columns, as the extraction writes them: DB2 stores the
# attributes as signed 32-bit numbers, so a set top bit reads negative.
MAX_INDEX = 65535
INT32 = (-(2 ** 31), 2 ** 31 - 1)


# A rank's level (#459), as scripts/read_spell_levels.py writes it.
MAX_LEVEL = 80
MAX_LEVELS_FILE = 1024 * 1024
LEVEL_LINE = re.compile(r"^        \[(\d{1,8})\] = (\d{1,3}),$")
LEVELS_BUILD = re.compile(r'^    build = "([^"\n]*)",$', re.M)


class Problem(Exception):
    pass


def read_levels(path):
    """The levels file (#459): its build and { spell ID: level }. Read as text,
    line by line, never run: every line of its levels block must be one
    `[ID] = level,` with a sane ID and level, each ID once."""
    with open(path, "rb") as f:
        raw = f.read(MAX_LEVELS_FILE + 1)
    if len(raw) > MAX_LEVELS_FILE:
        raise Problem(f"{path}: too large")
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        raise Problem(f"{path}: not UTF-8")
    match = LEVELS_BUILD.search(text)
    if not match or not BUILD_RE.match(match.group(1)):
        raise Problem(f"{path}: no build")
    lines = text.split("\n")
    try:
        start = lines.index("    levels = {")
        end = lines.index("    },", start)
    except ValueError:
        raise Problem(f"{path}: no levels block")
    levels = {}
    for line in lines[start + 1:end]:
        row = LEVEL_LINE.match(line)
        if not row:
            raise Problem(f"{path}: unexpected line in levels: {line[:60]!r}")
        spell_id, level = int(row.group(1)), int(row.group(2))
        check_id(spell_id, f"{path} levels")
        if not 1 <= level <= MAX_LEVEL:
            raise Problem(f"{path}: spell {spell_id} has level {level}")
        if spell_id in levels:
            raise Problem(f"{path}: spell {spell_id} twice")
        levels[spell_id] = level
    if not levels:
        raise Problem(f"{path}: no levels")
    return match.group(1), levels


def is_whole(value):
    # bool is an int in Python; floats (even 3.0) are refused, as are huge ints.
    return type(value) is int and 1 <= value <= MAX_SPELL_ID


def check_id(value, where):
    if not is_whole(value):
        raise Problem(f"{where}: spell ID {value!r} is not a whole number from 1 to {MAX_SPELL_ID}")
    return value


def load_json(path):
    def refuse(constant):
        raise Problem(f"{path}: {constant} is not valid JSON")

    try:
        with open(path, "rb") as handle:
            raw = handle.read()
    except OSError as err:
        raise Problem(f"cannot read {path}: {err}")
    try:
        return raw, json.loads(raw.decode("utf-8"), parse_constant=refuse)
    except (UnicodeDecodeError, ValueError) as err:
        raise Problem(f"{path} is not valid JSON: {err}")


def read_spells(data):
    """{id: (name, rank)} from the extracted file, or a Problem."""
    if not isinstance(data, dict) or data.get("schema") != 1:
        raise Problem("spell data: unknown schema (expected 1)")
    build = data.get("build")
    if not isinstance(build, str) or not BUILD_RE.match(build):
        raise Problem(f"spell data: odd build {build!r}")
    tables = data.get("tables")
    if not isinstance(tables, dict):
        raise Problem("spell data: no tables")
    for name in ("Spell", "SpellName"):
        if not isinstance(tables.get(name), dict) or not isinstance(tables[name].get("rows"), list):
            raise Problem(f"spell data: no {name} rows")
    names = {}
    for row in tables["SpellName"]["rows"]:
        if not isinstance(row, dict):
            raise Problem("spell data: a SpellName row is not an object")
        spell_id = check_id(row.get("ID"), "SpellName")
        name = row.get("Name_lang")
        if not isinstance(name, str) or not name or len(name) > MAX_NAME:
            raise Problem(f"SpellName {spell_id}: name must be a string of 1 to {MAX_NAME} characters")
        if spell_id in names:
            raise Problem(f"SpellName {spell_id}: duplicated")
        names[spell_id] = name
    ranks = {}
    for row in tables["Spell"]["rows"]:
        if not isinstance(row, dict):
            raise Problem("spell data: a Spell row is not an object")
        spell_id = check_id(row.get("ID"), "Spell")
        if spell_id in ranks:
            raise Problem(f"Spell {spell_id}: duplicated")
        sub = row.get("NameSubtext_lang", "")
        if not isinstance(sub, str) or len(sub) > MAX_NAME:
            raise Problem(f"Spell {spell_id}: odd rank text")
        match = re.fullmatch(r"Rank (\d{1,3})", sub)
        ranks[spell_id] = int(match.group(1)) if match else 0
    if set(names) != set(ranks):
        raise Problem("spell data: Spell and SpellName list different spells")
    return build, {i: (names[i], ranks[i]) for i in names}


def is_int(value, low, high):
    # bool is an int in Python; floats (even 3.0) are refused.
    return type(value) is int and low <= value <= high


def read_misc(data, spells):
    """{id: (DurationIndex, Attributes_0)} from each spell's default SpellMisc
    row (DifficultyID 0), or None when the data has no SpellMisc table. Every
    row is checked, default or not."""
    table = data["tables"].get("SpellMisc")
    if table is None:
        return None
    if not isinstance(table, dict) or not isinstance(table.get("rows"), list):
        raise Problem("spell data: no SpellMisc rows")
    misc = {}
    for row in table["rows"]:
        if not isinstance(row, dict):
            raise Problem("spell data: a SpellMisc row is not an object")
        spell_id = check_id(row.get("SpellID"), "SpellMisc")
        if spell_id not in spells:
            raise Problem(f"SpellMisc {spell_id}: a row for a spell the data doesn't name")
        for column, (low, high) in (("DifficultyID", (0, MAX_INDEX)), ("DurationIndex", (0, MAX_INDEX)),
                                    ("Attributes_0", INT32)):
            if not is_int(row.get(column), low, high):
                raise Problem(f"SpellMisc {spell_id}: {column} {row.get(column)!r} is not a whole number "
                              f"from {low} to {high}")
        if row["DifficultyID"] != 0:
            continue
        if spell_id in misc:
            raise Problem(f"SpellMisc {spell_id}: two default rows")
        misc[spell_id] = (row["DurationIndex"], row["Attributes_0"])
    return misc


def read_costed(data, spells):
    """The IDs with a SpellPower row (a cost), or None when the data has no
    SpellPower table."""
    table = data["tables"].get("SpellPower")
    if table is None:
        return None
    if not isinstance(table, dict) or not isinstance(table.get("rows"), list):
        raise Problem("spell data: no SpellPower rows")
    costed = set()
    for row in table["rows"]:
        if not isinstance(row, dict):
            raise Problem("spell data: a SpellPower row is not an object")
        spell_id = check_id(row.get("SpellID"), "SpellPower")
        if spell_id not in spells:
            raise Problem(f"SpellPower {spell_id}: a row for a spell the data doesn't name")
        costed.add(spell_id)
    return costed


def duration_text(spell_id, misc):
    """", duration 30: 30 minutes" for a rank's FOUND entry; empty without SpellMisc."""
    if misc is None:
        return ""
    if spell_id not in misc:
        return ", duration unknown: no SpellMisc row"
    index = misc[spell_id][0]
    return f", duration {index}: {DURATIONS.get(index, 'unknown')}"


def warnings_for(key, buff, spells, misc, costed, report, hand_count=0):
    """The report's warnings for one buff's ranks (#380). They never change the table."""
    ranks = buff["ranks"]
    if misc is not None:
        missing = [i for i in ranks if i not in misc]
        if missing:
            report.append(f"WARNING  {key}: no SpellMisc row for {missing}, so its duration is unknown")
        passive = [i for i in ranks if i in misc and misc[i][1] & PASSIVE]
        if passive:
            report.append(f"WARNING  {key}: passive (Attributes_0 has 0x40), not a buff you cast: {passive}")
        durations = sorted({misc[i][0] for i in ranks if i in misc})
        if len(durations) > 1:
            shown = ", ".join(f"{d} ({DURATIONS.get(d, 'unknown')})" for d in durations)
            report.append(f"WARNING  {key}: its ranks last differently: {shown}")
        if buff.get("toggle") and any(d != NEVER_RUNS_OUT for d in durations):
            report.append(f"WARNING  {key}: a toggle whose duration isn't 'never runs out' ({durations})")
        if not buff.get("toggle") and NEVER_RUNS_OUT in durations:
            report.append(f"WARNING  {key}: a timed buff whose duration is 'never runs out': a toggle?")
    if costed is not None:
        free = [i for i in ranks if i not in costed]
        if free:
            report.append(f"WARNING  {key}: no SpellPower row (no cost) for {free}")
    # Rank numbers by spell name: each from 1 up, with no gap.
    by_spell = {}
    for i in ranks:
        name, number = spells[i]
        if number:
            by_spell.setdefault(name, []).append(number)
    for name in sorted(by_spell):
        numbers = sorted(by_spell[name])
        expected = list(range(1, numbers[-1] + 1))
        if numbers != expected:
            absent = [n for n in expected if n not in numbers]
            if absent and len(absent) <= hand_count:
                hand_count -= len(absent)  # the buff's handRanks fill them (#379)
                absent = []
            twice = sorted({n for n in numbers if numbers.count(n) > 1})
            said = []
            if not absent and not twice:
                continue
            if absent:
                said.append("rank " + ", ".join(map(str, absent)) + " not in the data")
            if twice:
                said.append("rank " + ", ".join(map(str, twice)) + " more than once")
            report.append(f"WARNING  {key}: {name!r} has ranks {numbers}: " + "; ".join(said))


def by_name(spells):
    out = {}
    for spell_id, (name, _) in spells.items():
        out.setdefault(name, []).append(spell_id)
    return out


def ids_named(name, index, spells):
    """Every ID with this exact name, highest rank first."""
    ids = index.get(name, [])
    return sorted(ids, key=lambda i: (-spells[i][1], -i))


def read_buffs(data):
    if not isinstance(data, dict) or data.get("format") != 1:
        raise Problem("buff definitions: unknown format (expected 1)")
    classes = data.get("classes")
    if not isinstance(classes, dict) or not classes:
        raise Problem("buff definitions: no classes")
    removed = data.get("removed", [])
    if not isinstance(removed, list):
        raise Problem("buff definitions: removed must be a list")
    family_auras = data.get("familyAuras", {})
    if not isinstance(family_auras, dict):
        raise Problem("buff definitions: familyAuras must be an object")
    return classes, removed, family_auras


def group_cast(key, spec, buff, spells, index, report):
    """The group versions you can cast (GroupCasts.lua, #41), highest rank first.

    Each spell is found by name and rank number; `equals` is the buff's own
    rank of the same strength, found by its rank number. The reagent is an item
    ID, which the spell data does not cover: it is hand-listed in the buff
    definitions and only range-checked here (#209, #225).
    """
    if (not isinstance(spec, dict) or spec.get("scope") not in ("party", "class")
            or not isinstance(spec.get("spells"), list)):
        raise Problem(f"{key}: groupCast needs scope 'party' or 'class' and a list of spells")
    out = []
    for item in spec["spells"]:
        if not isinstance(item, dict) or not isinstance(item.get("name"), str):
            raise Problem(f"{key}: a groupCast spell needs a name")
        rank = item.get("rank", 0)
        equals_rank = item.get("equalsRank", 0)
        for number in (rank, equals_rank):
            if type(number) is not int or not 0 <= number <= 999:
                raise Problem(f"{key}: groupCast rank must be a whole number from 0 to 999")
        reagent = check_id(item.get("reagent"), f"{key} groupCast reagent")
        found = [i for i in ids_named(item["name"], index, spells) if spells[i][1] == rank]
        if len(found) != 1:
            report.append(f"NOT FOUND  {key}: group cast {item['name']!r} rank {rank}")
            continue
        if found[0] not in buff.get("group", []):
            raise Problem(f"{key}: group cast {found[0]} is not one of its group versions")
        same = [i for i in buff["ranks"] if i in spells and spells[i][1] == equals_rank]
        if len(same) != 1:
            raise Problem(f"{key}: no single rank {equals_rank} to match group cast {found[0]}")
        out.append({"id": found[0], "reagent": reagent, "equals": same[0]})
        report.append(f"FOUND  {key} group cast {found[0]} ({item['name']}), reagent item {reagent} (hand-listed), equals {same[0]}")
    return {"scope": spec["scope"], "spells": out} if out else None


def family_auras_of(family_auras, spells, index, rank_owner, report):
    """{family: [IDs]}: spells that count as wearing a family of self-buffs
    but are never offered (Aspect of the Cheetah, of the Pack and of the
    Beast, #44). Only those found are kept."""
    out = {}
    for family in sorted(family_auras):
        names = family_auras[family]
        if not KEY_RE.match(family) or not isinstance(names, list):
            raise Problem(f"familyAuras {family!r}: bad family or list")
        ids = []
        for name in names:
            if not isinstance(name, str) or not name:
                raise Problem(f"familyAuras {family}: a spell needs a name")
            found = ids_named(name, index, spells)
            if not found:
                report.append(f"NOT FOUND  family {family}: {name!r}")
            for i in found:
                if i in rank_owner:
                    raise Problem(f"spell {i} is a rank of {rank_owner[i]} and in family {family}'s other spells")
            ids.extend(found)
        if ids:
            out[family] = ids
            report.append(f"FOUND  family {family}: other spells {ids}")
    return out


def build(spells, classes, removed, family_auras=None, misc=None, costed=None, levels=None):
    index = by_name(spells)
    report = []
    out_classes = {}
    seen_keys = set()
    rank_owner = {}
    absent = []
    removed_ids = []

    for entry in removed:
        if not isinstance(entry, dict) or not isinstance(entry.get("key"), str) or not KEY_RE.match(entry["key"]):
            raise Problem("removed: each entry needs a key")
        ids = [check_id(i, f"removed {entry['key']}") for i in entry.get("ids", [])]
        if not ids or not isinstance(entry.get("reason"), str):
            raise Problem(f"removed {entry['key']}: needs ids and a reason")
        if entry["key"] in seen_keys:
            raise Problem(f"key {entry['key']} is used twice")
        seen_keys.add(entry["key"])
        # keepKey: the key stays known, so saved settings that name the buff
        # still load and keep their values. Without it (Salvation, #208: a
        # buff Blizzard confirmed removed) saved mentions are dropped as before.
        if entry.get("keepKey") is True:
            absent.append(entry["key"])
        removed_ids.extend(ids)
        for i in ids:
            shown = (spells[i][0] + duration_text(i, misc)) if i in spells else "not in the data"
            report.append(f"REMOVED  {entry['key']}: {i} ({shown}) is in the removed list: {entry['reason']}")
            if misc is not None and i in misc and misc[i][1] & PASSIVE:
                report.append(f"WARNING  {entry['key']}: passive (Attributes_0 has 0x40), not a buff you cast: [{i}]")

    for cls in sorted(classes):
        if not CLASS_RE.match(cls) or not isinstance(classes[cls], list):
            raise Problem(f"class {cls!r}: bad name or list")
        buffs = []
        for spec in classes[cls]:
            key = spec.get("key") if isinstance(spec, dict) else None
            if not isinstance(key, str) or not KEY_RE.match(key):
                raise Problem(f"class {cls}: a buff needs a key like 'motw'")
            if key in seen_keys:
                raise Problem(f"key {key} is used twice")
            seen_keys.add(key)
            name = spec.get("name")
            if not isinstance(name, str) or not name:
                raise Problem(f"{key}: needs the spell's name")
            ranks = ids_named(name, index, spells)
            # One buff made of two spells (#44): Ice Armor then Frost Armor,
            # Demon Armor then Demon Skin. Their ranks follow the main name's.
            also = spec.get("alsoNames", [])
            if not isinstance(also, list) or not all(isinstance(n, str) and n for n in also):
                raise Problem(f"{key}: alsoNames must be a list of spell names")
            for also_name in also:
                found = ids_named(also_name, index, spells)
                if not found:
                    report.append(f"NOT FOUND  {key}: also-named spell {also_name!r}")
                if ranks:
                    ranks = ranks + found
            # handIds (#350): IDs hand-listed, from a Forever source the owner
            # gave, for a spell the extraction doesn't have (Water Walking,
            # 546), used only while the data has no spell of that name. None
            # may be another spell in the data. The table marks the buff
            # handListed, and the addon then offers it only when the client
            # names its spell exactly as `name` (BuffData.lua): the tools never
            # checked the ID.
            hand_listed = False
            if "handIds" in spec:
                hand = spec["handIds"]
                if not isinstance(hand, list) or not hand or len(set(map(repr, hand))) != len(hand):
                    raise Problem(f"{key}: handIds must be a list of spell IDs, each once")
                for i in hand:
                    check_id(i, f"{key} handIds")
                    if i in spells and spells[i][0] != name:
                        raise Problem(f"{key}: hand-listed ID {i} is {spells[i][0]!r} in the data, not {name!r}")
                if also:
                    raise Problem(f"{key}: handIds can't be used with alsoNames")
                if ranks:
                    report.append(f"FOUND  {key}: the data has {name!r} now; remove its handIds {hand}")
                else:
                    ranks = list(hand)
                    hand_listed = True
                    report.append(f"HAND-LISTED  {cls} {key}: {name!r} is not in the data; "
                                  f"hand-listed IDs {hand} are used, offered only when the client names them {name!r}")
            # handRanks (#379): lower ranks of a buff the data does have, whose
            # IDs the extraction missed (Trueshot Aura rank 1 and 2, found in
            # Forever's later build, 1.60.1.70938), highest first. Each is
            # added after the data's ranks, and only while the data has none
            # of that ID; the next extraction can add them to
            # scripts/data/forever-spell-ids-extra.txt, and this then says to
            # drop them.
            data_ranks = list(ranks)
            hand_ranks = []
            if "handRanks" in spec:
                hand = spec["handRanks"]
                if "handIds" in spec or not data_ranks:
                    raise Problem(f"{key}: handRanks needs ranks in the data and can't be used with handIds")
                if not isinstance(hand, list) or not hand or len(set(map(repr, hand))) != len(hand):
                    raise Problem(f"{key}: handRanks must be a list of spell IDs, each once")
                for i in hand:
                    check_id(i, f"{key} handRanks")
                    if i in spells and spells[i][0] != name:
                        raise Problem(f"{key}: hand-listed rank {i} is {spells[i][0]!r} in the data, not {name!r}")
                    if i in spells:
                        report.append(f"FOUND  {key}: the data has {i} ({spells[i][0]!r}) now; remove it from handRanks")
                    else:
                        hand_ranks.append(i)
                if hand_ranks:
                    report.append(f"HAND-LISTED  {cls} {key}: ranks {hand_ranks} are not in the data; "
                                  f"used after {data_ranks}")
            if hand_ranks:
                # They must be exactly the lowest ranks the data lacks, so the
                # table stays highest rank first (#379's architecture review).
                numbers = sorted(spells[i][1] for i in data_ranks if i in spells)
                missing = [n for n in range(1, (numbers[-1] if numbers else 0) + 1) if n not in numbers]
                if missing != list(range(1, len(hand_ranks) + 1)):
                    raise Problem(f"{key}: handRanks {hand_ranks} must be exactly the lowest ranks the data lacks "
                                  f"(rank 1 to {len(hand_ranks)}); the data's rank numbers are {numbers}")
            ranks = data_ranks + hand_ranks
            if not ranks:
                absent.append(key)
                report.append(f"NOT FOUND  {key}: no spell named {name!r} in the data; the buff is left out")
                continue
            buff = {"key": key, "name": name, "ranks": ranks}
            if levels is not None:
                # Each rank's level, beside it (#459): the button casts the
                # highest rank a player's level allows.
                lacking = [i for i in ranks if i not in levels]
                if lacking:
                    raise Problem(f"{key}: no level for ranks {lacking}; re-run scripts/read_spell_levels.py")
                buff["levels"] = [levels[i] for i in ranks]
                if any(a < b for a, b in zip(buff["levels"], buff["levels"][1:])):
                    report.append(f"WARNING  {key}: a lower rank has a higher level: {buff['levels']}")
            group = []
            for group_name in spec.get("group", []):
                found = ids_named(group_name, index, spells)
                if not found:
                    report.append(f"NOT FOUND  {key}: group spell {group_name!r}")
                group.extend(found)
            blockers = []
            for blocker_name in spec.get("blockers", []):
                found = ids_named(blocker_name, index, spells)
                if not found:
                    report.append(f"NOT FOUND  {key}: blocker {blocker_name!r}")
                blockers.extend(found)
            # handBlockerIds (#350): other spells that do the same job, from a
            # Forever source the owner gave, kept whether or not the data has
            # them (Water Walking's item and potion effects). One the data has
            # must carry the buff's own name.
            hand_blockers = spec.get("handBlockerIds", [])
            if not isinstance(hand_blockers, list):
                raise Problem(f"{key}: handBlockerIds must be a list of spell IDs")
            for blocker_id in hand_blockers:
                check_id(blocker_id, f"{key} handBlockerIds")
                if blocker_id in ranks:
                    raise Problem(f"{key}: hand-listed blocker {blocker_id} is one of its own ranks")
                if blocker_id in spells and spells[blocker_id][0] != name:
                    raise Problem(f"{key}: hand-listed blocker {blocker_id} is {spells[blocker_id][0]!r} in the data")
                blockers.append(blocker_id)
                report.append(f"HAND-LISTED  {key}: blocker spell {blocker_id}")
            for blocker_id in spec.get("blockerIds", []):
                check_id(blocker_id, f"{key} blocker")
                if blocker_id in spells:
                    blockers.append(blocker_id)
                else:
                    report.append(f"NOT FOUND  {key}: blocker spell {blocker_id}")
            if group:
                buff["group"] = group
            if blockers:
                buff["blockers"] = blockers
            if "family" in spec:
                if not isinstance(spec["family"], str) or not KEY_RE.match(spec["family"]):
                    raise Problem(f"{key}: bad family")
                buff["family"] = spec["family"]
            if "defaultRule" in spec:
                if spec["defaultRule"] not in ("all", "tanks", "notTanks", "classes"):
                    raise Problem(f"{key}: unknown defaultRule {spec['defaultRule']!r}")
                buff["defaultRule"] = spec["defaultRule"]
            if "defaultClasses" in spec:
                classes_list = spec["defaultClasses"]
                if (not isinstance(classes_list, list) or not classes_list
                        or len(set(classes_list)) != len(classes_list)
                        or not all(isinstance(c, str) and CLASS_RE.match(c) for c in classes_list)):
                    raise Problem(f"{key}: defaultClasses must be a list of class names, each once")
                buff["defaultClasses"] = classes_list
            if "groupCast" in spec:
                cast = group_cast(key, spec["groupCast"], buff, spells, index, report)
                if cast:
                    buff["groupCast"] = cast
            for flag in FLAGS:
                if spec.get(flag) is True:
                    buff[flag] = True
            if hand_listed:
                buff["handListed"] = True
            if buff.get("requestOnly"):
                for field in NOT_FOR_REQUEST_ONLY:
                    if field in buff:
                        raise Problem(f"{key}: a request-only buff can't have {field}")
            for flag in SELF_ONLY_FLAGS:
                if buff.get(flag) and not buff.get("selfCast"):
                    raise Problem(f"{key}: {flag} is for self-buffs (selfCast) only")
            if buff.get("selfCast") and ("group" in buff or "groupCast" in buff or "defaultRule" in buff):
                raise Problem(f"{key}: a self-buff has no group version and no rule for who gets it")
            for i in ranks:
                if i in rank_owner:
                    raise Problem(f"spell {i} is a rank of both {rank_owner[i]} and {key}")
                rank_owner[i] = key
            for field in ("group", "blockers"):
                if len(set(buff.get(field, []))) != len(buff.get(field, [])):
                    raise Problem(f"{key}: duplicate ID in {field}")
            if not hand_listed:
                used = ", ".join(f"{i} ({spells[i][0]}{', rank ' + str(spells[i][1]) if spells[i][1] else ''}"
                                 f"{duration_text(i, misc)})" for i in data_ranks)
                report.append(f"FOUND  {cls} {key}: ranks {used}")
                warnings_for(key, dict(buff, ranks=data_ranks), spells, misc, costed, report, len(hand_ranks))
            if group:
                report.append(f"FOUND  {key} group versions {group}")
            if blockers:
                report.append(f"FOUND  {key} blockers {blockers}")
            buffs.append(buff)
        # A class none of whose buffs are in the data has no list (#44: the
        # hunter's Aspects before their spells are extracted).
        if buffs:
            out_classes[cls] = buffs
    for i in removed_ids:
        if i in rank_owner:
            raise Problem(f"spell {i} is both removed and a rank of {rank_owner[i]}")
    families = family_auras_of(family_auras or {}, spells, index, rank_owner, report)
    return out_classes, absent, sorted(set(removed_ids)), report, families


def lua_list(ids):
    return "{ " + ", ".join(str(i) for i in ids) + " }"


def lua_string(text):
    return json.dumps(text, ensure_ascii=True)


def short_spells(classes, misc):
    """The ranks and group versions whose base duration is short, sorted (#617)."""
    if misc is None:
        return []
    ids = set()
    for buffs in classes.values():
        for buff in buffs:
            for spell_id in list(buff["ranks"]) + list(buff.get("group", [])):
                if spell_id in misc and misc[spell_id][0] in SHORT_DURATIONS:
                    ids.add(spell_id)
    return sorted(ids)


def wrapped(words, indent="        "):
    """words joined by spaces into rows of at most 100 characters."""
    rows, row = [], ""
    for word in words:
        if row and len(row) + 1 + len(word) > 100:
            rows.append(row)
            row = word
        else:
            row = word if not row else row + " " + word
    if row:
        rows.append(row)
    return [indent + r for r in rows]


def render(build_id, digest, source_name, classes, absent, removed_ids, families=None, levels_build=None,
           short_ids=None):
    lines = [
        "-- GENERATED by scripts/gen_spell_table.py (#209). Do not edit by hand:",
        "-- change scripts/spell-buffs.json or re-run the extraction, then re-run the",
        "-- generator (CONTRIBUTING.md, \"Releasing\"). spec/bufftable_spec.lua checks it.",
        "local _, ns = ...",
        "",
        "ns.BuffTable = {",
        f"    format = {FORMAT},",
        f"    build = {lua_string(build_id)},",
        f"    source = {lua_string(source_name)},",
        f"    sourceSha256 = {lua_string(digest)},",
    ]
    if levels_build:
        lines.append(f"    levelsBuild = {lua_string(levels_build)},")
    lines += [
        "    classes = {",
    ]
    for cls in sorted(classes):
        lines.append(f"        {cls} = {{")
        for buff in classes[cls]:
            parts = [f"key = {lua_string(buff['key'])}", f"name = {lua_string(buff['name'])}",
                     f"ranks = {lua_list(buff['ranks'])}"]
            if "levels" in buff:
                parts.append(f"levels = {lua_list(buff['levels'])}")
            for field in ("group", "blockers"):
                if field in buff:
                    parts.append(f"{field} = {lua_list(buff[field])}")
            if "family" in buff:
                parts.append(f"family = {lua_string(buff['family'])}")
            if "groupCast" in buff:
                spells_text = "\n".join(
                    f"                        {{ id = {c['id']}, reagent = {c['reagent']}, equals = {c['equals']} }},"
                    for c in buff["groupCast"]["spells"])
                parts.append('groupCast = {\n                    scope = ' + lua_string(buff["groupCast"]["scope"])
                             + ',\n                    spells = {\n'
                             + spells_text + "\n                    },\n                }")
            if "defaultRule" in buff:
                parts.append(f"defaultRule = {lua_string(buff['defaultRule'])}")
            if "defaultClasses" in buff:
                parts.append("defaultClasses = {\n" + "\n".join(
                    f"                    {c} = true," for c in buff["defaultClasses"]) + "\n                }")
            for flag in OUT_FLAGS:
                if buff.get(flag):
                    parts.append(f"{flag} = true")
            lines.append("            {")
            lines.extend(f"                {part}," for part in parts)
            lines.append("            },")
        lines.append("        },")
    lines.append("    },")
    lines.append("    -- Buffs left out: their keys stay known so saved settings still load.")
    # Wrapped, so the file stays within the lint's line length (#44 added many).
    rows = wrapped([lua_string(k) + "," for k in sorted(absent)])
    if len(rows) <= 1:
        lines.append("    absent = { " + "".join(rows).strip().rstrip(",") + " },")
    else:
        lines.append("    absent = {")
        lines.extend(rows)
        lines.append("    },")
    if families:
        lines.append("    -- Spells that count as wearing a family of self-buffs, never offered (#44).")
        lines.append("    familyAuras = {")
        for family in sorted(families):
            lines.append(f"        {family} = {lua_list(families[family])},")
        lines.append("    },")
    lines.append("    -- Spells of buffs the game no longer has (the removed list): an aura with one is passed over.")
    lines.append("    removedSpells = " + lua_list(removed_ids) + ",")
    if short_ids:
        lines.append("    -- Spells whose base duration is 10 minutes or less (#617): renewed with a minute left.")
        lines.append("    shortSpells = {")
        lines.extend(wrapped([f"{i}," for i in short_ids]))
        lines.append("    },")
    lines.append("}")
    return "\n".join(lines) + "\n"


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--spells", required=True)
    parser.add_argument("--buffs", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--levels", help="each rank's level (scripts/read_spell_levels.py, #459)")
    parser.add_argument("--report", help="also write the found / not found report here")
    args = parser.parse_args(argv)
    try:
        raw, spell_json = load_json(args.spells)
        _, buff_json = load_json(args.buffs)
        build_id, spells = read_spells(spell_json)
        misc = read_misc(spell_json, spells)
        costed = read_costed(spell_json, spells)
        classes, removed, family_auras = read_buffs(buff_json)
        levels_build, levels = read_levels(args.levels) if args.levels else (None, None)
        out_classes, absent, removed_ids, report, families = build(spells, classes, removed, family_auras, misc, costed,
                                                                   levels)
        text = render(build_id, hashlib.sha256(raw).hexdigest(), os.path.basename(args.spells),
                      out_classes, absent, removed_ids, families, levels_build, short_spells(out_classes, misc))
    except Problem as err:
        print(f"gen_spell_table: {err}", file=sys.stderr)
        print("gen_spell_table: nothing written", file=sys.stderr)
        return 1
    header = f"Forever build {build_id}, source SHA-256 {hashlib.sha256(raw).hexdigest()}\n"
    if misc is None:
        header += "WARNING  the data has no SpellMisc table: no durations or passives shown\n"
    if costed is None:
        header += "WARNING  the data has no SpellPower table: no costs checked\n"
    if levels is None:
        header += "WARNING  no --levels: the table has no rank levels, and the button offers no buff to others\n"
    else:
        header += f"Rank levels from build {levels_build} ({len(levels)} spells)\n"
    report_text = header + "\n".join(report) + "\n"
    directory = os.path.dirname(os.path.abspath(args.out))
    handle, temp = tempfile.mkstemp(dir=directory, prefix=".bufftable-")
    try:
        with os.fdopen(handle, "w", encoding="utf-8", newline="\n") as out:
            out.write(text)
        os.chmod(temp, 0o644)
        os.replace(temp, args.out)
    except OSError as err:
        if os.path.exists(temp):
            os.unlink(temp)
        print(f"gen_spell_table: cannot write {args.out}: {err}", file=sys.stderr)
        return 1
    if args.report:
        with open(args.report, "w", encoding="utf-8") as out:
            out.write(report_text)
    sys.stdout.write(report_text)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
