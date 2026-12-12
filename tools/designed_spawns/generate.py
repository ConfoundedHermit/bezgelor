#!/usr/bin/env python3
"""Designed spawns for the quest creatures the world data does not have (#102).

`creature_spawns.json` is the NexusForever world database: retail captures. Quest
NPCs, objects and monsters that were never captured (phased NPCs, script-spawned
objects) have no spawn, and the quests that need them stop. This tool places them
where the quest says they are, from the client's own tables:

  * receivers: Quest2 WorldLocation2IdReceiver (and the alternate receivers),
    one receiver per quest, as any of them takes the hand-in;
  * objective targets: the objective's map markers (QuestObjective
    worldLocationsIdIndicator00-03, WorldLocation2), one per marker, a ring of
    them around a marker when it needs several (an objective whose text names a
    vehicle to board, and the ride after it with the same TargetGroup: the
    vehicle alone, not the tour's sights the group also holds); a kill target that hides in
    another unit (the objective's targetGroupIdRewardPane names that unit too)
    beside that unit's captured spawns within the markers, one per spawn;
  * givers: the receiver location of the quest it is given after (the chain
    rule), else its own quest's receiver location when the giver is the receiver
    too, else the first objective's marker;
  * a receiver captured or placed only out of view (more than 200 m, or in another world)
    of its quest's receiver location: a second spawn there (report 35's question);
  * a quest with no receiver location of its own: a receiver at each alternate
    receiver location that has none within 50 m (Getting a Head 5863);
  * a giver whose quest's accept prerequisite is an InSubZone (type 26, Equal)
    condition on a zone the giver does not stand in: a second spawn inside that
    zone, at the quest's receiver location (when it is the receiver too), else
    the receiver location of the quest it follows, else the first objective's
    marker there;
  * an activation objective with no marker in a spawned world that needs more units than
    exist: its QuestDirection's first location in a spawned world (the units stand on a ring
    there); with no direction either, a ring round the target's first captured spawn (guess);
  * a talk objective with no marker in a spawned world: its QuestDirection's first location
    there (the client's arrow for "Meet with ... inside the Augmentation Chamber");
  * path mission targets (Assassinate, Demolition, Rescue, SWAT, Explorer
    ActivateChecklist): the mission's own location rows (PathMission
    worldLocation2Id00-03);
  * a creature none of these places, where Jabbithole's users saw it for that quest
    (jabbithole_positions.json, tools/ground_truth/jabbithole_positions.py), provenance reference;
  * with neither: the quest giver's own spawn (labelled so). Above level 30 an objective
    with no marker first takes its QuestDirection's location, and no unit is guessed beside a
    giver when its quest has a place of its own in another world, when the giver stands outside
    the worlds of the quest's own places and zone, or when it is a kill target
    (`guess_beside_giver`).

A unit a rule places where no player can use it is stood by hand, after all the rules, on the spot
the client data and the capture give (CORRECTED_PLACES, each with its reason and reports).

An activation objective needs its `count` in distinct live units (a used unit
counts once until it respawns). When fewer live units exist, the tool tops the
objective up on those same markers, group members with no spawn yet first, up
to `count`; a kill objective too where the capture saw no creature on its
markers. An activation whose standing group members all lack an activation spell gets the
members that have one (Rowsdower at Stake 7000). A creature none of those source rows names is written to `unplaced` with the
reason, never guessed. Every entry carries a `basis` (and a `provenance`) saying
which of those it used.

No two units stand in one place: a position within 1 m of any spawn the world
already has (a captured live spawn or a designed unit, of whatever creature) is
refused, and the placement moves to the next ring slot of the same marker
(`place_on`), so a rule does not lose its unit to a taken spot. A unit set off its
marker onto the ring stands on the terrain there when the marker itself stands on the
terrain (`grounded`): the ring keeps the marker's height, which on a slope floated the unit
out of the client's 5 m reach or buried it (A Healing Hand 6575). Only the 40 m
same-creature spacing keeps unrelated units apart. The result,
`apps/bezgelor_data/priv/data/designed_spawns.json`, is checked in so that the
placements can be read, argued with and edited; docs/design/designed-values.md
("Designed spawns") records the rules.

Usage (from the repository root; needs the client tables for display ids):

    python3 tools/designed_spawns/generate.py [--client-db $XDG_DATA_HOME/bezgelor/client-data/DB]
        [--terrain $BEZGELOR_TERRAIN_DIR] [--check]

The terrain (`tools/terrain/extract_terrain.py`) puts ring units on the ground; without a
world's terrain file they keep their marker's height.

`--check` writes nothing and exits 1 when the checked-in file differs from what the tool would write.
"""
import argparse
import collections
import json
import math
import os
import re
DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')  # external inputs live here by default
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/')
sys.path.insert(0, os.path.join(ROOT, 'tools/tbl_extractor'))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'terrain'))

# The quests that matter for levelling a new character (the day-one test): the
# worlds of every faction's start and first levelling zones, up to this level,
# and the quests of the world's own faction or both: Exile Northern Wilds (426),
# Everstar Grove (990) and Alizar (51); Dominion Levian Bay (1387), Crimson Isle
# (870) and the Eastern continent (22).
FACTION_ENUM_OF_WORLD = {426: (0, 2), 990: (0, 2), 51: (0, 2), 1387: (1, 2), 870: (1, 2), 22: (1, 2)}
WORLDS = list(FACTION_ENUM_OF_WORLD)
# Levels 1-50: the whole levelling path (raised from 30 in 1.1.2).
MAX_LEVEL = 50
# Up to this level (the band of the first milestone) a quest is placed wherever its giver stands, as it always was;
# above it only a quest of a levelling zone is, and a unit whose quest has a place of its own in another world is never
# guessed beside a giver here (`guess_beside_giver`): a Farside quest (world 1421) must not get a guessed unit beside a
# giver captured in Auroria or at a capital's spaceport.
UNGATED_LEVEL = 20
# The top of the band as 1.1 placed it. Above it (levels 31-50, placed since 1.1.2) an objective target with no marker
# and no capture stands where the objective's QuestDirection (the client's direction arrow) leads, a kill target is never
# guessed round its quest giver, and no unit is guessed beside a giver outside the world of the quest's own zone
# (`guess_beside_giver`). At or below it the 1.1 placements are kept as they were played: the same rules would move 33
# guessed units of levels 6-30, Captain Thokov's hand placement among them.
BAND_1_1_LEVEL = 30
# Zones whose other-faction quests are placed in a world too: Whitevale's Dominion half stands in the Exile world 51.
WORLD_ZONE_FACTIONS = {51: {'Whitevale': (1,)}}
_zone_family = lambda zid: None   # set in main() once the zone tables are read
# Quests outside the rules above that are placed anyway, each with the world its units stand in. The five Whitevale
# quests that were named here (5357, 5532, 5535, 5539, 5546) are inside the band and the levelling zones now.
# 8873 "Straining to be Heard" (Dominion, level 28, Illium; the audit for levels 26-30): Illium is a capital, not a
# levelling zone, so a quest above UNGATED_LEVEL was never placed; its receiver 61415 had no spawn although its objective
# markers (WorldLocation2 40027) are in world 22.
# 9645 "Rock 'Em Shock 'Em" (Exile, level 10, a Shade's Eve quest in Thayd; player reports 1181, 1272, 1402): its
# Quest2 zone (WorldZone 1) is no levelling zone, so it was never in scope; its giver and receiver, the Game Facilitator
# 65383, stood in no world, and its receiver location (WorldLocation2 47258) is in world 51.
EXTRA_QUESTS = {8873: 22, 9645: 51}
# Objectives at or below BAND_1_1_LEVEL with no map marker whose unit stands at the first location of the
# objective's QuestDirection (the client's direction arrow), as above the band, instead of guessed round the quest
# giver. Each is named after a review, since the rule for the whole band would move ten more 1.1 placements
# (docs/design/designed-values.md, "Designed spawns"). Objective -> why.
DIRECTION_OBJECTIVES = {
    # "Follow the Data" (6970, level 10): "Reload the Identity Module in the Identity Core Chamber". The module
    # (33948) stood beside the quest giver on the surface, 1.37 km from the chamber; QuestDirection 171's first entry,
    # WorldLocation2 26368, is in the chamber (zone 1755), and the player reports filed there stood within 6 m of it.
    12794: 'Follow the Data (6970): the Identity Module in the Identity Core Chamber',
}
# Designed spawns that the rules place where no player can use them, each stood by hand on the spot the client data and
# the capture give, after every rule has run (`correct_places`), so nothing else the rules place moves with them and the
# 1 m rule between spawns does not apply. (world, creature, quest) -> (position, why). A correction that matches no
# placed unit, or more than one, stops the run. Captured units are moved in designed_spawn_moves.json instead.
CORRECTED_PLACES = {
    # "Calling the Arkship" (4926), objective 6960 "Speak with Technician Nanci behind the Chronicle House": the rule put
    # 18761 (Technician Nanci - Personal, never captured) on the marker WorldLocation2 13559 but 3 m to the side, since
    # the capture's Technician Nanci - Objective (18617) stands on it, which was inside the rock behind the Chronicle
    # House (production reports 1004 and 1818: "inside of a Rock"; 1818's player stood 3 m above her). 18617 is
    # retail's Nanci, captured 0.06 m from the marker and shown only while 4926 is not taken (prerequisiteIdVisibility
    # 6524), so the Nanci the step names stands on that spot; before the quest is taken both stand there.
    (51, 18761, 4926): ((5245.442, -882.4587, -2349.449),
                        "stood where the capture saw Technician Nanci - Objective (18617), retail's Nanci, 0.06 m from "
                        "the marker; the ring place beside it was inside the rock (production reports 1004, 1818)"),
    # "Portside of Starboard" (5578), objective 8685 "Free Young Migisi": the rule stood 25413 (Young Migisi - Personal
    # Spawn on Wooden Stake) on the objective's marker WorldLocation2 17980, the hull door outside (8232 "Enter the
    # Fortune's Fool through the hull door" has the same marker), 200 m above the room the players are in (production
    # reports 708 and 1703, both filed inside after the kill step). QuestDirection 214 sends a player in WorldZone 1833
    # to WorldLocation2 17981, the room where the capture has Redmoon First Mate Darguna (24100), Blackbeak (24106) and
    # the Wooden Stake (25412) that 25413's row names; Migisi stands on that stake.
    (51, 25413, 5578): ((3966.749, -1191.766, -140.5911),
                        "stood on the captured Wooden Stake (25412) in the room inside the Fortune's Fool where "
                        "QuestDirection 214 leads (WorldLocation2 17981); the marker is the hull door outside, 200 m "
                        "above (production reports 708, 1703)"),
    # The museum's relic pedestals (New Imperial Museum of Illium, WorldZone 4380): the objectives of these three relic
    # quests have no map marker, so the rules guessed the unit beside the quest giver (levels 13-22, the band kept as
    # played): the Warhammer 53834 1.7 km from the museum, the Stormseeker Tech-Tome 53610 1.8 km away, and the Megadroid
    # Positronic Chip 53813 in the Exile world 51 beside its giver Whitevale. Each stands on its objective's QuestDirection
    # entry in the museum, the marker the client's direction arrow leads to (16485 -> WorldLocation2 42140, 16499 -> 42356,
    # 16493 -> 42307), on the museum floor (y -1033.205, measured in the game, as Artemis Zin stands: the marker's own
    # height, -1032.306, floats 0.9 m). The floor is taken as flat between Artemis Zin's spot and these pedestals.
    # Jabbithole's users saw each unit within 1 m of its marker (jabbithole_positions.json, 2 sightings each).
    (22, 53610, 9092): ((22, (-3372.154, -1033.205, -1673.113)),
                        "stands on the Stormseeker Tech-Tome objective 16485's QuestDirection 2164 entry, WorldLocation2 42140 "
                        "in the museum (zone 4380), on the museum floor; the rule put it beside the giver 53366 (reports 2103, 2119; "
                        "Jabbithole sightings at (-3372, -1032, -1673))"),
    (22, 53834, 9143): ((22, (-3372.087, -1033.205, -1685.699)),
                        "stands on the Warhammer objective 16499's QuestDirection 2163 entry, WorldLocation2 42356 in the museum "
                        "(zone 4380), on the museum floor; the rule put it beside the giver 53840, 1.7 km away (reports 2103, 2119, "
                        "2144; Jabbithole sightings at (-3372, -1032, -1685))"),
    (51, 53813, 9139): ((22, (-3390.033, -1033.205, -1673.228)),
                        "stands on the Chip objective 16493's QuestDirection 2159 entry, WorldLocation2 42307 in the museum "
                        "(zone 4380, world 22), on the museum floor; the rule put it in world 51 beside the giver 53812 (report 2145; "
                        "Jabbithole sightings at (-3390, -1032, -1673))"),
}
# Repeatable (daily and periodic) quests are left out of the rules by default: there are 650 of them
# in the band and none was ever placed. These are placed anyway, each with the reason. The audit
# (docs/design/quest-gear-audit-16-20.md) found "Chomping at the Roots" (Galeras level 20, Oakby Farm
# daily) with a giver, a hand-in and three crop objects that stand in no world, and the data to place
# them (an objective marker in world 51).
PLACED_REPEATABLES = {
    9257: 'Galeras level 20 daily: giver Farmer Fieldstar and the Pumpkin, Radish and Corn objects, objective marker in world 51',
    # The audit for levels 26-30 (docs/design/quest-gear-audit-26-30.md): the Whitevale "Special Delivery" dailies (Exile 5837,
    # Dominion 9105) have an activate objective (8766 / 16448) whose targets 26429, 26667, 26668 (TargetGroup 6286) stand in no world,
    # and an objective marker (WorldLocation2 19297).
    5837: 'Whitevale level 26 daily (Exile): three delivery objects 26429, 26667, 26668, objective marker 19297',
    9105: 'Whitevale level 26 daily (Dominion): the same objects, objective marker 19297',
    # Production, 2026-12-06: 46 characters held it, none ever handed it in; nobody stood at the hand-in.
    9645: "Rock 'Em Shock 'Em, Thayd level 10 (Shade's Eve): giver and receiver Game Facilitator 65383 at the receiver location 47258",
    # Production, 2026-12-10 (#1058): the taste-test step (objective 18316, SucceedCSI on the Festive Mystery Drink 63439)
    # has no spawn in the captured or generated world, so the drink never appears. Its objective marker is WorldLocation2 46903.
    9586: "Mixing Mayhem, Thayd level 12 (Shade's Eve): the Festive Mystery Drink 63439 at the taste-test step's marker 46903",
    # The Dominion twin (zone 2191, Auroria, world 22): its three gather steps (18317-18319, the same TargetGroups 10726, 10727
    # and 10789 as the Exile steps 18404-18406) and its drink step 18320 (marker 46901) have markers in world 22, where none of
    # the creatures 63430, 63745, 63746 or 63439 has a spawn (the captured ones are Shindig Hollow's, world 51).
    9587: "Mixing Mayhem, Auroria level 12 (Shade's Eve, Dominion): the gather targets 63430, 63745, 63746 at their markers "
          "47243, 47221-47224, 47239-47241 and the Festive Mystery Drink 63439 at the Parade Grounds marker 46901",
}

# Quests whose several units of one creature may stand near each other (the 40 m same-creature spacing, `NEARBY`, is
# waived): a gather step of count 6 on four markers needs six nodes, and the spacing would drop the second unit of a
# marker's ring (the client's count would then be out of reach, with respawn 60 s, on four nodes). Quest -> why.
CLUSTERED_QUESTS = {
    9587: 'Mixing Mayhem (Dominion): steps 18318 and 18319 collect 6 of one plant or bug from three or four markers',
}

# Designed spawns that a switch in bezgelor_world (config :bezgelor_world, <switch>: false) leaves out:
# a placement the tool makes where retail's own spot is not known, so it can be turned off without a
# data change. Quest -> the switch its entries carry (BezgelorWorld.DesignedSpawns, `switch`).
SWITCHED_QUESTS = {
    9586: 'mixing_mayhem_drink',
    9587: 'mixing_mayhem_dominion',
    8818: 'fezar_units',
}

# Quests whose objective units stand at the quest's own markers even though the creature already stands elsewhere
# in the world: the rules take a creature that has a spawn in the world as placed, which suits a quest and its
# faction twin standing at one place, not a twin whose giver and markers are 90 m away. "An All-Consuming Passion"
# (Dominion 8818, GitHub #969): its Dazed Mutation 46429, Loving Mutation 46525 and Tunneling Mutation 56504 are the
# units the Exile twin 8806 (Varill Goldwood, WorldLocation2 37879) placed first, 90 m from Fezar (37974), where the
# lure and the reunion are, and from the kill marker 43637. A creature counts as placed here when one stands within
# `radius + NEARBY` of the objective's marker. Quest -> why. Switched (`SWITCHED_QUESTS`).
OWN_MARKER_QUESTS = {
    8818: 'the Dominion twin of 8806: Fezar and the markers stand 90 m from the units placed for the Exile Varill Goldwood',
}


def repeats(q):
    """Is the quest repeatable (Quest2 questRepeatPeriodEnum) and not one of PLACED_REPEATABLES?"""
    return q.get('questRepeatPeriodEnum', 0) != 0 and q['ID'] not in PLACED_REPEATABLES
# The zones a character levels through (WorldZone names); chain quests of other zones are not placed. Farside, Arcterra
# and Star-Comm Basin are listed so their quests are considered, but their worlds (1421, 3335, 2979) have no spawns: their
# units are listed unplaced, with that reason.
LEVELLING_ZONES = {'Northern Wilds', 'Algoroc', 'Celestion', 'Everstar Grove', 'Crimson Isle', 'Levian Bay', 'Deradune', 'Ellevar', 'Galeras', 'Auroria', 'Whitevale',
                   'Wilderrun', 'Farside', 'Murkmire', 'Malgrave', 'Grimvault', 'Arcterra', 'Star-Comm Basin'}
# The capital cities hold the same faction's low-level quests (the coverage sweep covers them).
CAPITAL_ZONES = {'Thayd', 'Illium'}

# Designed values (docs/design/designed-values.md "Designed spawns").
RING_MIN, RING_MAX = 3.0, 12.0   # units from the marker for several spawns on one marker
MAX_SPAWNS_PER_OBJECTIVE = 12
RESPAWN_MS = 60_000              # kill targets and objects to use
NEARBY = 40.0                    # the same creature isn't placed twice this close
HIDE_OFFSET = 2.0                # a kill target that hides in another unit stands this far beside it
PLACE_ATTEMPTS = 24              # ring places tried before a unit is dropped for want of a free spot
STACK_RADIUS = 5.0               # two receivers of one quest this close are one hand-in, one too many
GOLDEN_ANGLE = math.pi * (3 - math.sqrt(5))   # a retry turns this far round the ring from the place before
ON_GROUND = 1.0                  # a marker this close to the terrain stands on it; its ring units do too
# Markers whose units stand on the terrain under them, whatever the marker's own height (`grounded`). A marker off the
# ground by more than ON_GROUND keeps its units at its height, which put them underground or in the air; these are
# the ones the reports show, each with the ground the players stood on. Marker id -> why.
TERRAIN_MARKERS = {
    # Mixing Mayhem (9586), objective 18316: WorldLocation2 46903 (Shindig Hollow) stands at -834.4, 4.0 m over the terrain
    # (-838.4). The player of report 1307 stood at -838.4 beside it: the festival deck the captured NPCs stand on
    # (-835.35) is not in the client's world, so the drink stands on the ground.
    46903: "Mixing Mayhem (9586): the marker is 4.0 m over the terrain of Shindig Hollow, where the players stand (report 1307)",
    # Mixing Mayhem (Dominion 9587): the markers of the gather steps are wide areas whose centre height is not the ground
    # (47224 stands 4.2 m under the terrain at its centre, 47221 2.8 m over it), and the Parade Grounds marker 46901 of the
    # taste test 1.1 m over it. Their units stand on the terrain under them.
    46901: "Mixing Mayhem (9587): the Parade Grounds marker is 1.1 m over the terrain",
    47221: "Mixing Mayhem (9587): the marker's centre is 2.8 m over the terrain; the plants stand on the ground",
    47224: "Mixing Mayhem (9587): the marker's centre is 4.2 m under the terrain; the plants stand on the ground",
    # The Storm's Power (6576), objective 10373: WorldLocation2 23696 stands 24 m under the terrain (-742.0 at its centre)
    # while the players of reports 1558 and 1619 stood at -756 to -759 beside it (terrain -757.3 at 1558's spot). Its six
    # ring units (30817-30821) stood 8 to 33 m under the ground.
    23696: "The Storm's Power (6576): the marker is 24 m under the terrain it is in; its ring units stood 8-33 m under the "
           "ground the players stand on (reports 1558, 1619)",
    # Burn the Vermin Out (5360), objective 7848: WorldLocation2 30951 stands 2.5 m over the terrain (-996.5 at its centre).
    # The four turrets (22696-22699) stood at its height: 22697 5.3 m under the ground, 22696 2.6 m under, 22698 and 22699
    # 1.2 to 2.5 m in the air. Report 2188 stood at -992.9 beside 22696, the terrain there being about -993.0.
    30951: "Burn the Vermin Out (5360): the marker is 2.5 m over the terrain; the turrets stood 5.3 m under to 2.5 m over "
           "the ground (reports 2140, 2188)",
    # Skywatch Must Hold (4733), objective 6538 (kill of 6): WorldLocation2 12815 (Galeras, zone 979) stands at -878.6,
    # 10.6 m under the terrain (-868.0 at its centre). Its six ring units (17359, 17361 twice, 22312, 22313, 22318) stood
    # 8.8 to 10.6 m under the ground and attacked from there. Report 2280 stood at -868.1 beside 22313, the terrain
    # there being -868.1: open ground, not a cave.
    12815: "Skywatch Must Hold (4733): the marker is 10.6 m under the terrain at Skywatch; its six foes stood 9 to 11 m "
           "under the ground and attacked from there (report 2280)",
}

# Creatures of the Combat Training Room (an instanced map, #103): placed by its
# instance definition, not in the open world.
TRAINING_ROOM = {70966, 70967, 70968, 70975, 71382, 71386}


def encounter_bosses():
    """The Creature2 ids an instance names as a boss: its encounters' bosses (both difficulties, and `defeated_by`)
    and its spawns with `role` "boss". The instance spawns them in its own map. A dungeon quest's objective to defeat
    or activate one ("Wrathbone Must Fall", 9798: Wrathbone 67944, the last boss of Protogames Academy; quest 6837's
    Rage Logic 32326 / 69099) has no map marker, and a guess round the quest giver put the boss in the open world
    beside the recruiter (production reports 1077 and 1783), where he dropped the dungeon's loot. One rule, for every
    objective role: such a boss is never guessed into the open world, and a kill of one is not listed unplaced."""
    ids = set()
    for f in sorted(os.listdir(DATA + 'instances')):
        if not f.endswith('.json'):
            continue
        inst = json.load(open(DATA + 'instances/' + f))
        for e in inst.get('encounters', []) or []:
            c = e.get('creature_id')
            ids.update(v for v in (c.values() if isinstance(c, dict) else [c]) if isinstance(v, int))
            ids.update(v for v in (e.get('defeated_by') or []) if isinstance(v, int))
        for sp in inst.get('spawns', []) or []:
            if isinstance(sp, dict) and sp.get('role') == 'boss':
                c = sp.get('creature_id')
                ids.update(v for v in (c.values() if isinstance(c, dict) else [c]) if isinstance(v, int))
    return ids

# The entity type a unit is created as: Creature2 CreationTypeEnum, as the retail captures
# carry it (in all 97,188 captured creature and object spawns each creation type is one
# entity type, the same number but for 20, SimpleCollidable 32, and 18, BindPoint 19). A designed spawn takes it when it is one of the
# unit kinds the zone spawns through the creature pipeline (NonPlayer 0, CollectableUnit 8,
# Simple 10, AiTurret 13, SimpleCollidable 32: ServerEntityCreate's unit model); any other
# kind (a door, a portal, a taxi: their own systems) stays NonPlayer. Report 49: the
# Skeech Burrows of 5960 (26640, CreationTypeEnum 10) were spawned as NonPlayer units,
# which a player's area attack hits, and they then fought back.
CAPTURED_ENTITY_TYPE = {20: 32, 18: 19}
UNIT_ENTITY_TYPES = (0, 8, 10, 13, 32)


# Creature2 CreationTypeEnum 14, InstancePortal: a training-room entrance (`place_training_entrances`).
INSTANCE_PORTAL = 14
TRAINING_ENTRANCES = {71103, 71122, 71123, 71124}


def entity_type(creature):
    t = creature.get('CreationTypeEnum', 0) or 0
    t = CAPTURED_ENTITY_TYPE.get(t, t)
    return t if t in UNIT_ENTITY_TYPES else 0


KILL = (2, 46)
KILL_GROUP = (8, 16)
ACTIVATE = (5, 9, 12)
ACTIVATE_GROUP = (14, 23)

# ActivateEntity objectives whose `data` is not a unit, though the number is also a Creature2 id: nothing is placed
# for them. "The Amenities of Lightreach" (9165): "Find the Lightreach Mailbox / Taxi Kiosk / the Transmat Terminal"
# (16585-16587) have `data` 7029, 7030, 7031, which name a dungeon power crystal, a governor of Auroria and a stub
# fire elemental, while each marker stands on the real unit (Mailbox 47108, Taxi Kiosk 33199, Transmat Terminal
# 34955, all in the world data). Placing the creatures put a stray power crystal and fire elemental in Lightreach
# Mission (reports 219, 423). The server counts the real units (`ObjectiveRules`, designed credit units).
NOT_UNIT_DATA = {16585, 16586, 16587}


def display_entries(client_db):
    """Creature2DisplayGroupEntry rows by display group.

    The first entry of a creature's group is the display info the spawn def carries. Read
    from the client table when it is present; otherwise from the committed extraction
    (`Creature2DisplayGroupEntry.json`), so the tool still runs (and is deterministic) on a
    machine without the retail client tables.
    """
    from tbl_extractor import TblExtractor
    path = os.path.join(client_db, 'Creature2DisplayGroupEntry.tbl')
    entries = collections.defaultdict(list)
    if os.path.exists(path):
        for r in TblExtractor(path).extract():
            entries[r['creature2DisplayGroupId']].append(r)
        return entries
    for g in load('Creature2DisplayGroupEntry.json'):
        entries[g['ID']] = [{'id': i, 'creature2DisplayInfoId': e[0]} for i, e in enumerate(g.get('entries', []))]
    return entries


def beyond_band(q):
    """Is the quest above the level band (or above UNGATED_LEVEL outside the levelling zones) and not one of EXTRA_QUESTS?"""
    if q['ID'] in EXTRA_QUESTS:
        return False
    return q['conLevel'] > MAX_LEVEL or (q['conLevel'] > UNGATED_LEVEL and _zone_family(q.get('worldZoneId') or 0) is None)


def faction_ok(q, world):
    """Is the quest one of the faction(s) whose levelling zones the world holds (or an EXTRA_QUESTS one of this world)?"""
    f = q.get('questPlayerFactionEnum')
    if f in FACTION_ENUM_OF_WORLD[world] or EXTRA_QUESTS.get(q['ID']) == world:
        return True
    return q['conLevel'] > UNGATED_LEVEL and f in WORLD_ZONE_FACTIONS.get(world, {}).get(_zone_family(q.get('worldZoneId') or 0), ())


def load(name):
    d = json.load(open(DATA + name))
    ks = [k for k in d if k != '_comment']
    return d[ks[0]] if len(ks) == 1 else d


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--client-db', default=os.path.join(DATA_HOME, 'client-data', 'DB'))
    ap.add_argument('--out', default=DATA + 'designed_spawns.json')
    ap.add_argument('--terrain', default=os.environ.get('BEZGELOR_TERRAIN_DIR') or os.path.join(DATA_HOME, 'terrain'))
    ap.add_argument('--check', action='store_true', help='exit 1 when --out differs from what the tool would write')
    args = ap.parse_args()

    entries = display_entries(args.client_db)

    creatures = {}
    for i in range(1, 5):
        for c in load('creatures_part%d.json' % i):
            creatures[c['ID']] = c
    texts = load('texts.json')
    quests = {q['ID']: q for q in load('quests.json')}
    # A Widow's Closure (9153) reuses Final Farewell's marker at Renzo's corpse (40430).
    # Its quest text and the captured wife (53909) place the hand-in in Thayd instead.
    widow_quest = quests.get(9153)
    if widow_quest is not None and widow_quest.get('WorldLocation2IdReceiver') == 40430:
        widow_quest['WorldLocation2IdReceiver'] = 0
    objectives = {o['ID']: o for o in load('quest_objectives.json')}
    groups = {g['ID']: g for g in load('TargetGroup.json')}
    wl = {w['ID']: w for w in load('world_locations.json')}
    prerequisites = {p['ID']: p for p in load('prerequisites.json')}
    directions = {d['ID']: d for d in load('QuestDirection.json')}
    direction_entries = {e['ID']: e for e in load('QuestDirectionEntry.json')}

    # Spawns the server makes: creatures, and the object kinds Zone.Creatures
    # spawns (8, 12, 19, 14, and HarvestUnits quests are about, which count as
    # spawned here when any exists).
    # (per world: a creature the capture put on another continent is still missing here)
    spawned_ids = collections.defaultdict(set)
    in_world = collections.defaultdict(lambda: collections.defaultdict(list))
    live_in_world = collections.defaultdict(lambda: collections.defaultdict(list))
    # Every live spawn of a world, whatever its creature: the 1 m rule below keeps a
    # designed unit off any of them, and every designed unit off any other.
    live_all = collections.defaultdict(list)
    placed_all = collections.defaultdict(list)
    captured_creatures = collections.defaultdict(list)   # captured NonPlayer spawns: where the capture saw a creature
    spawn_areas = collections.defaultdict(list)
    for z in json.load(open(DATA + 'creature_spawns.json'))['zone_spawns']:
        for kind in ('creature_spawns', 'object_spawns', 'resource_spawns'):
            for s in z.get(kind, []):
                cid = s['creature_id']
                in_world[z['world_id']][cid].append(s['position'])
                spawn_areas[cid].append((z['world_id'], s.get('area_id', 0)))
                if kind == 'creature_spawns' or s.get('entity_type') in (8, 12, 19, 14, 5):
                    spawned_ids[z['world_id']].add(cid)
                    live_in_world[z['world_id']][cid].append(s['position'])
                    live_all[z['world_id']].append(s['position'])
                if kind == 'creature_spawns' and s.get('entity_type', 0) == 0:
                    captured_creatures[z['world_id']].append(s['position'])

    any_spawned = set().union(*spawned_ids.values())
    bosses = encounter_bosses()

    # How many live units the world data already has (captured live spawns), per creature:
    # the audit's `too_few_spawns` counts a creature's spawn places the same way, one per
    # captured live spawn plus one per designed spawn (the counter below).
    captured_live_count = collections.Counter()
    for _w in live_in_world:
        for _cid, _ps in live_in_world[_w].items():
            captured_live_count[_cid] += len(_ps)
    designed_counts = collections.Counter()

    def name(cid):
        c = creatures.get(cid)
        return texts.get(str(c.get('localizedTextIdName'))) if c else None

    def members(gid, seen=()):
        g = groups.get(gid)
        if not g or gid in seen:
            return []
        ms = [g.get('data%d' % i, 0) for i in range(7)]
        ms = [m for m in ms if m]
        if g['type'] in (1, 9):
            return ms
        if g['type'] in (10, 11):
            out = []
            for m in ms:
                out += members(m, seen + (gid,))
            return out
        return []

    def named(data, tg):
        if data != 0 and data in creatures and data != tg:
            return [data]
        if tg != 0:
            return members(tg)
        if data != 0:
            return members(data)
        return []

    def targets(o):
        """(role, creature ids) an objective needs, like the day-one bot's plan."""
        t, data, tg = o['type'], o['data'], o.get('targetGroupIdRewardPane', 0)
        if o['ID'] in NOT_UNIT_DATA:
            return None, []
        if t in KILL:
            return 'kill', [data]
        if t in KILL_GROUP:
            return 'kill', members(data)
        if t == 15:
            # data can be a deleted or "[TEMPLATE]" creature; the objective's TargetGroup then names the targets
            real = data in creatures and not (name(data) or '').startswith('[TEMPLATE]')
            return 'kill', list(dict.fromkeys(([data] if real else members(data)) + members(tg)))
        if t == 5 and tg != 0 and (linked_vehicles(o) or tour_groups().get(tg)):
            # Boarding the vehicle the text names is how it is done, and the ride objective after it
            # with the same TargetGroup is done when the ride ends (escort_routes.json `ride`): the
            # vehicle alone stands on the marker. The rest of the TargetGroup are a tour's sights,
            # seen from the ride; no table places them, and a ring of them on the boarding marker
            # hid the vehicle ("Hop on Aexa's Tour Hot Rod", 18912: nine holograms round the Hot
            # Rod, the tester replication 2026-10-22).
            return 'activate', linked_vehicles(o) or tour_groups()[tg]
        if t == 5 and tg != 0:
            return 'activate', list(dict.fromkeys(named(data, tg) + members(tg)))
        if t == 5 and (o.get('flags', 0) & 0x2A) == 0x0A:
            # A hidden, required, sequential step completes with the step before it
            # (Quest.ObjectiveRules.hidden_follow_up?/1): nothing is used for it. Its `data` is the
            # Spell4 of the scripted event (8295 of Capture the Mercenary 5607: Spell4 30705); a
            # Creature2 of the same number is an unrelated effect unit, not a target.
            return None, []
        if t in ACTIVATE and named(data, tg):
            return 'activate', named(data, tg)
        if t in ACTIVATE_GROUP:
            return 'activate', members(data)
        if t == 10:
            return 'activate', [data] if data in creatures else members(data if data else tg)
        if t == 21:
            return 'activate', [data]
        if t == 28 and tg != 0:
            return 'activate', members(tg)
        if t == 32 and tg != 0:
            ms = members(tg)
            return ('activate', ms) if any(has_activate(m) for m in ms) else ('kill', ms)
        if t == 3:
            return 'talk', named(data, tg)
        if t == 18:
            return 'talk', members(data)
        if t == 4 and tg != 0:
            return 'activate', members(tg)
        return None, []

    def linked_vehicles(o):
        """Vehicles (Creature2 CreationTypeEnum 3 or 9 with a UnitVehicle) the objective's text names: boarding
        one is how the objective is done, whatever its TargetGroup holds ("Hop on $(creature=69791) for a tour of
        Illium", 18912, whose TargetGroup 12582 holds only the tour's sights; 9898's holds its Grinder too)."""
        text = texts.get(str(o.get('localizedTextIdFull') or 0)) or ''
        return [cid for cid in map(int, re.findall(r'\$\(creature=(\d+)\)', text))
                if cid in creatures and creatures[cid].get('CreationTypeEnum') in (3, 9)
                and creatures[cid].get('unitVehicleId')]

    tour_group_cache = {}

    def tour_groups():
        """TargetGroup -> the vehicles of the ActivateEntity objectives with that group whose text names a
        vehicle (`linked_vehicles`): a tour's boarding group, which its ride objective shares."""
        if not tour_group_cache:
            tour_group_cache[None] = []
            for ob in objectives.values():
                g = ob.get('targetGroupIdRewardPane', 0)
                if ob['type'] == 5 and g and linked_vehicles(ob):
                    tour_group_cache.setdefault(g, [])
                    tour_group_cache[g] = list(dict.fromkeys(tour_group_cache[g] + linked_vehicles(ob)))
        return tour_group_cache

    def has_activate(cid):
        c = creatures.get(cid)
        return bool(c) and any(c.get('spell4IdActivate0%d' % i, 0) for i in range(4))

    def usable(role, ids):
        """The members an activation can be done on: those with an activation spell, when any member has one.
        A TargetGroup can mix the unit the player uses with look-alikes that cannot be used (Rowsdower at Stake
        7000: TargetGroup 4015's captured Rowsdowers 32882, 33411 and 45892 have no spell4IdActivate; 33385,
        the quest's own, has 35900 and stood nowhere)."""
        if role == 'activate' and any(has_activate(i) for i in ids):
            return [i for i in ids if has_activate(i)]
        return ids

    def ids_of(c, prefix):
        return [c[k] for k in sorted(c) if k.startswith(prefix) and isinstance(c[k], int) and c[k] > 0]

    givers = collections.defaultdict(list)
    receivers = collections.defaultdict(list)
    for cid, c in creatures.items():
        for q in ids_of(c, 'questIdGiven'):
            givers[q].append(cid)
        for q in ids_of(c, 'questIdReceive'):
            receivers[q].append(cid)

    def receiver_for(qid, rec):
        """The one receiver of quest `qid` that stands at its receiver location.

        A quest's receivers (Creature2 questIdReceive) are alternatives: any of them takes
        the hand-in. Report 52: the four Artemis Zins of "Unlocking Knowledge" (5861) stood
        together at its receiver location, three of them the Deradune and Ellevar copies the
        capture saw on the other continent. One stands there: one with no captured spawn
        anywhere (the others stand where they were seen), else one whose visibility
        prerequisite names the quest (the copy the client shows for this hand-in: Scout Furlo
        23103, shown once 3297 is achieved), else the lowest id.
        """
        def names_quest(cid):
            p = prerequisites.get(creatures[cid].get('prerequisiteIdVisibility') or 0) or {}
            return any(p.get('prerequisiteTypeId%d' % i) and p.get('objectId%d' % i) == qid for i in range(3))

        return min(rec, key=lambda cid: (cid in any_spawned, not names_quest(cid), cid))

    def quest_objectives(q):
        return [objectives[q[k]] for k in ('objective0', 'objective01', 'objective02', 'objective03', 'objective04', 'objective05')
                if q.get(k) and q[k] in objectives]

    def markers(o):
        out = []
        for i in range(4):
            w = wl.get(o.get('worldLocationsIdIndicator0%d' % i, 0))
            if w:
                out.append(w)
        return out

    def direction_markers(o, worlds):
        """The place an objective without a map marker of its own is at: the first location of
        its QuestDirection (the client's direction arrow for the objective; the server reads the
        first one as "where the objective is" too, `Quest.Info`) that lies in one of `worlds`.
        Returned as a stand-in marker (a copy of the WorldLocation2 row, with the direction and
        entry it came from in `_direction`).
        """
        d = directions.get(o.get('questDirectionId', 0))
        if not d:
            return []
        for i in range(16):
            e = direction_entries.get(d.get('questDirectionEntryId%02d' % i, 0))
            w = wl.get(e['worldLocation2Id']) if e else None
            if w and w['worldId'] in worlds:
                return [dict(w, _direction=(d['ID'], e['ID']))]
        return []

    def live_count(cid):
        return captured_live_count[cid] + designed_counts[cid]

    def units_short(o, ids):
        """Does the objective have fewer live units (captured, and designed so far) than the
        count it needs, as far as the generator places them (MAX_SPAWNS_PER_OBJECTIVE)?"""
        count = max(o.get('count', 1), 1)
        return count > 1 and sum(live_count(i) for i in ids) < min(count, MAX_SPAWNS_PER_OBJECTIVE)

    def target_markers(o, role, ids, worlds):
        """Where an objective's targets are placed: its map markers in `worlds`; when an
        activation has none there and needs more units than exist (a used unit counts once
        until it respawns: a checklist of one placed unit never completes), the first place its
        QuestDirection leads to in `worlds`."""
        mk = [m for m in markers(o) if m['worldId'] in worlds]
        if mk or role != 'activate' or not units_short(o, ids):
            return mk
        # An objective whose own markers lead into an instance is placed by the instance's
        # definition (the Combat Training Room's dummies): its direction is the way in.
        if any(m['worldId'] in instance_worlds for m in markers(o)):
            return mk
        return direction_markers(o, worlds)

    def objective_label(o, role, n, m):
        if '_freed' in m:
            return ('objective %d has no marker: at the holder Creature2 %d of the quest\'s "free" objective (%s of %d): guess'
                    % (o['ID'], m['_freed'], role, n))
        if '_direction' in m:
            return ('objective %d has no marker: QuestDirection %d entry %d, WorldLocation2 %d (%s of %d)'
                    % (o['ID'], m['_direction'][0], m['_direction'][1], m['ID'], role, n))
        return 'objective %d marker WorldLocation2 %d (%s of %d)' % (o['ID'], m['ID'], role, n)

    def display_info(cid):
        es = sorted(entries.get(creatures[cid].get('creature2DisplayGroupId', 0), []), key=lambda e: e['id'])
        return es[0]['creature2DisplayInfoId'] if es else 0

    placed = collections.defaultdict(list)  # (world, cid) -> [position]
    designed_ids = set()
    out = []

    def place(world, cid, pos, zone, quest_id, role, label, respawn, repeat=False, provenance=None):
        # Never a second unit within a metre of any spawn the world already makes, of
        # whatever creature (a captured live spawn, or a designed unit this run): two
        # spawns in one place are one too many, and the two may be different creatures.
        for p in live_all[world] + placed_all[world]:
            if math.dist(tuple(p), tuple(pos)) < 1.0:
                return False
        # A repeat (a top-up's second unit of the same creature) is meant to stand
        # near the first; the 1 m check above is what keeps them apart.
        for p in placed[(world, cid)]:
            if math.dist(p, pos) < NEARBY and role != 'kill' and not repeat:
                return False
        placed[(world, cid)].append(pos)
        placed_all[world].append(list(pos))
        designed_ids.add(cid)
        designed_counts[cid] += 1
        spawned_ids[world].add(cid)
        in_world[world][cid].append(list(pos))
        c = creatures[cid]
        level = c.get('maxLevel') or c.get('minLevel') or (quests[quest_id]['conLevel'] if quest_id in quests else 1)
        out.append({
            'world_id': world, 'creature_id': cid,
            'entity_type': INSTANCE_PORTAL if role == 'entrance' else entity_type(c), 'position': [round(v, 3) for v in pos],
            'rotation': [0.0, 0.0, 0.0], 'area_id': zone, 'display_info': display_info(cid),
            'faction1': c.get('factionId', 0), 'faction2': c.get('factionId', 0),
            'level': level, 'respawn_time_ms': respawn, 'quest_id': quest_id, 'role': role,
            # The name is the client's text (Creature2.localizedTextIdName); the
            # creature id is enough (BezgelorData.Names resolves it at load), and
            # `name` below is only the generator's filter for template rows.
            'basis': label,
            'provenance': provenance or ('guess' if label.endswith(': guess') else 'derived'),
        })
        return True

    # A hostile kill target whose objective marker lies in another world (an instance) stands, by the
    # rule below, beside the quest giver: in a town square that puts a hostile next to the NPC the player
    # must return to (Captain Thokov, quest 3770 "Finish Him!", beside Deadeye Brightland in Tremor Ridge:
    # the owner was attacked on arriving by the Camp Icefury exit, 2026-11-30). These stand apart instead:
    # creature -> (position, reason).
    KILL_APART = {
        13147: ((3847.5, -1013.9, -4605.2),
                'Captain Thokov at the Deadstar attack site north of Tremor Ridge (a Deceased Deadstar lies there), '
                '40 m from the quest giver'),
    }

    def ring(center, radius, j, n):
        if n <= 1:
            return list(center)
        r = max(RING_MIN, min(RING_MAX, radius * 0.5))
        a = 2 * math.pi * j / n
        return [center[0] + r * math.cos(a), center[1], center[2] + r * math.sin(a)]

    def ring_at(center, radius, a):
        r = max(RING_MIN, min(RING_MAX, radius * 0.5))
        return [center[0] + r * math.cos(a), center[1], center[2] + r * math.sin(a)]

    world_rows = {w['ID']: w for w in load('World.json')}
    terrains = {}

    def ground_height(world, x, z):
        """The terrain height under (x, z) in `world` (tools/terrain), or None without its file."""
        if world not in terrains:
            from check_spawns import Terrain
            name = ((world_rows.get(world) or {}).get('assetPath') or '').replace('\\', '/').split('/')[-1]
            path = os.path.join(args.terrain, name + '.bzt')
            terrains[world] = Terrain(path).height if name and os.path.exists(path) else None
        height = terrains[world]
        return height(x, z) if height else None

    def grounded(world, m, pos):
        """`pos` on the terrain when it is a ring place off the marker `m` and the marker stands on
        the terrain (within ON_GROUND): the ring keeps the marker's height, and on a slope that
        floats the unit or buries it. A Healing Hand (6575): the Injured Radiant Guard 12 m east of
        marker 23637 stood 5.3 m above the terrain, beyond the client's 5 m reach (a client test,
        2026-12-02: 'can't click'), and the one 12 m west 1.8 m under it. A marker off the
        terrain (a building, a bridge, a cave) leaves its ring at its own height: the terrain is
        not that floor; so does terrain that rises or falls more than the ring's own distance
        from the marker (a cliff, or a height map with no floor there: 2,330 m up beside
        marker 39350 of quest 8132)."""
        center = (m['position0'], m['position1'], m['position2'])
        if m.get('ID') in TERRAIN_MARKERS:
            here = ground_height(world, pos[0], pos[2])
            return pos if here is None else [pos[0], here, pos[2]]
        off = math.hypot(pos[0] - center[0], pos[2] - center[2])
        if off < 0.01:
            return pos
        at_marker = ground_height(world, center[0], center[2])
        here = ground_height(world, pos[0], pos[2])
        if at_marker is None or here is None or abs(center[1] - at_marker) > ON_GROUND \
                or abs(here - center[1]) > off:
            return pos
        return [pos[0], here, pos[2]]

    def marker_slot(markers, slot, count, attempt):
        """(position, marker) for the unit at `slot` of `count` across `markers`, after
        `attempt` earlier positions for that unit were refused.

        The first attempt is the unit's own ring slot on its marker; a refusal tries
        another place on the same ring, so a place is always tried rather than the unit
        dropped. Each retry turns by the golden angle from the slot before (report 50:
        the next of 24 slots stood 2 units from a taken one, and two Skeech Burrows of
        5960 stood side by side on each marker), so the units of a crowded marker spread
        around it. A single unit on a point (no ring) offsets onto a small ring around
        it once the point is taken.
        """
        m = markers[slot % len(markers)]
        center = (m['position0'], m['position1'], m['position2'])
        share = (sum(1 for k in range(count) if k % len(markers) == slot % len(markers))
                 if count > 1 else 1)
        if attempt == 0:
            if share > 1:
                return ring(center, m['radius'], slot // len(markers), share), m
            return list(center), m
        if share > 1:
            planned = 2 * math.pi * (slot // len(markers)) / share
            return ring_at(center, m['radius'], planned + attempt * GOLDEN_ANGLE), m
        return ring_at(center, 0.0, (attempt - 1) * GOLDEN_ANGLE), m

    def point_marker(center, radius=0.0, zone=0):
        """A stand-in WorldLocation2 row for a placement that has only a point (a spawn
        position, a mission's location): the same triangle marker_slot reads."""
        return {'ID': 0, 'position0': center[0], 'position1': center[1], 'position2': center[2],
                'radius': radius, 'worldZoneId': zone}

    def place_on(world, cid, markers, slot, count, quest_id, role, label, respawn, repeat=False):
        """Place a unit on the marker or location its rule gives it, at the first slot no
        other unit (any creature) already holds. `label` is a string or a
        `marker -> string` callable naming the position actually used. Returns True when
        the unit is placed; a rule never loses a unit to a taken spot while a free slot
        on its own marker remains.
        """
        for attempt in range(PLACE_ATTEMPTS):
            pos, m = marker_slot(markers, slot, count, attempt)
            pos = grounded(m.get('worldId', world), m, pos)
            text = label(m) if callable(label) else label
            if place(m.get('worldId', world), cid, pos, m.get('worldZoneId', 0), quest_id, role, text, respawn, repeat):
                return True
        return False

    def hiding_places(world, o, ids, mk):
        """Captured spawns, within the objective's markers, of the creatures a kill objective's
        targets hide in: the objective's targetGroupIdRewardPane names them beside the targets
        ("Kill $m(creature=30600) hiding in $m(creature=31054)", Flush the Ambush 6625, group
        3570 = the Suspicious Bushes). Nearest the first marker first."""
        tg = o.get('targetGroupIdRewardPane', 0)
        if not tg:
            return []
        others = [m for m in dict.fromkeys(members(tg)) if m not in ids]
        areas = [((m['position0'], m['position1'], m['position2']), m['radius']) for m in mk]
        found = [(cid, tuple(p)) for cid in others for p in live_in_world[world].get(cid, [])
                 if any(math.dist(tuple(p), c) <= r for c, r in areas)]
        first = areas[0][0]
        return sorted(found, key=lambda e: (math.dist(e[1], first), e[0], e[1]))

    def place_hiding(world, o, role, ids, mk, n, qid, respawn):
        """A kill objective whose targets hide in other units (`hiding_places`): one target beside
        each hiding place in turn, rather than a ring on the marker. The ring put the five
        Bonerazer Ambushers of 6625 within 12 units of each other in a marker 186 units wide,
        where they were fought four at a time; the bushes stand 33 to 66 units apart. True when
        the rule applied."""
        if role != 'kill':
            return False
        hides = hiding_places(world, o, ids, mk)
        if not hides:
            return False
        zone = mk[0].get('worldZoneId', 0)
        for j in range(n):
            hid, (x, y, z) = hides[j % len(hides)]
            place_on(world, ids[j % len(ids)], [point_marker((x + HIDE_OFFSET, y, z), 0.0, zone)], 0, 1, qid, role,
                     'objective %d: beside a spawn of %d it hides in (targetGroupIdRewardPane %d, %s of %d)'
                     % (o['ID'], hid, o['targetGroupIdRewardPane'], role, n), respawn)
        return True

    def one_pass():
        before = len(out)
        for world in WORLDS:
            offered = {}
            for cid, ps in in_world[world].items():
                c = creatures.get(cid)
                if not c:
                    continue
                for q in ids_of(c, 'questIdGiven'):
                    offered.setdefault(q, []).append((cid, ps[0]))
            for qid in sorted(offered):
                q = quests.get(qid)
                if not q or beyond_band(q) or not faction_ok(q, world):
                    continue
                if q['type'] == 5 or repeats(q) or (q.get('flags', 0) & 0x80000):
                    continue
                giver_pos = offered[qid][0][1]
                giver_cid = offered[qid][0][0]

                # receivers
                rec = [r for r in receivers.get(qid, []) if r in creatures and r not in TRAINING_ROOM]
                if rec and not any(r in spawned_ids[world] for r in rec) and not (q.get('flags', 0) & 0x8):
                    locs = [wl.get(q.get('WorldLocation2IdReceiver', 0))] + [wl.get(q.get('worldLocation2IdAltReceiver0%d' % i, 0)) for i in range(3)]
                    locs = [w for w in locs if w and w['worldId'] == world]
                    # One of them (`receiver_for`): the receivers are alternatives.
                    cid = receiver_for(qid, rec)
                    if locs:
                        w = locs[0]
                        place_on(world, cid, [w], 0, 1, qid, 'receiver',
                                 'quest %d receiver location (WorldLocation2 %d)' % (qid, w['ID']), 0)
                    elif cid not in any_spawned and guess_beside_giver(q, world, 'receiver', receiver_locations_anywhere(q)):
                        # (else handed in on another continent, where it stands)
                        place_on(world, cid, [point_marker((giver_pos[0] + 4.0, giver_pos[1], giver_pos[2] + 4.0))], 0, 1, qid, 'receiver',
                                 "beside the quest giver %d (no receiver location in Quest2): guess" % giver_cid, 0)

                # objectives: those with a marker first, so that an objective without
                # one (a checklist of the same creatures) doesn't place them again
                objs = quest_objectives(q)
                objs.sort(key=lambda o: 0 if [m for m in markers(o) if m['worldId'] == world] else 1)
                for o in objs:
                    role, ids = targets(o)
                    if not role or not ids:
                        continue
                    ids = [i for i in dict.fromkeys(ids) if i in creatures and i not in TRAINING_ROOM]
                    if qid in OWN_MARKER_QUESTS:
                        # The units of this quest's own markers: those of its creatures with none near them.
                        own = [m for m in markers(o) if m['worldId'] == world]
                        ids = [i for i in ids
                               if own and not any(math.dist(tuple(p), (m['position0'], m['position1'], m['position2'])) <= m['radius'] + NEARBY
                                                  for m in own for p in in_world[world][i])]
                        if not ids:
                            continue
                    elif (ids and any(i in spawned_ids[world] for i in ids)
                            and not any(i in spawned_ids[world] for i in usable(role, ids))):
                        # The members standing here cannot be activated; the ones that can stand nowhere here.
                        ids = usable(role, ids)
                    elif not ids or any(i in spawned_ids[world] for i in ids):
                        continue
                    mk = target_markers(o, role, ids, {world})
                    # Without a marker here the creatures are only invented when they
                    # exist nowhere (a guess beside the quest giver); with one, when
                    # they are missing from this world.
                    if not mk and any(i in any_spawned for i in ids):
                        continue
                    if not mk and all(placed[(world, i)] for i in ids):
                        continue
                    if not mk:
                        # An instance's boss (`encounter_bosses`) is spawned by the instance, never guessed into this world.
                        ids = [i for i in ids if not placed[(world, i)] and i not in bosses]
                        if not ids:
                            continue
                    if not mk and q['conLevel'] > UNGATED_LEVEL and markers(o):
                        # The objective's markers are in another world: its units stand there (`place_missing_creatures`),
                        # or are listed unplaced when that world has no spawns (Farside, Arcterra); never round a giver here.
                        continue
                    # A talk target without a marker stands where its QuestDirection points first ("Meet with
                    # the Augmentation Avatar inside the Augmentation Chamber", 6969: in the chamber, not by the
                    # quest giver 800 m away).
                    if not mk and (role == 'talk' or o['ID'] in DIRECTION_OBJECTIVES):
                        mk = direction_markers(o, {world})
                    if not mk and q['conLevel'] > BAND_1_1_LEVEL:
                        # No marker: the client's own direction arrow for the objective, before a guess.
                        mk = direction_markers(o, {world})
                    if not mk and not guess_beside_giver(q, world, role, []):
                        continue
                    count = max(o.get('count', 1), 1) if role != 'talk' else 1
                    n = max(min(count, MAX_SPAWNS_PER_OBJECTIVE), len(ids)) if role != 'talk' else len(ids)
                    respawn = 0 if role == 'talk' else RESPAWN_MS
                    if mk and place_hiding(world, o, role, ids, mk, n, qid, respawn):
                        continue
                    for j in range(n):
                        cid = ids[j % len(ids)]
                        if mk:
                            place_on(world, cid, mk, j, n, qid, role,
                                     lambda m, o=o, role=role, n=n: objective_label(o, role, n, m),
                                     respawn, repeat='_direction' in mk[0] or qid in CLUSTERED_QUESTS)
                        elif cid in KILL_APART:
                            place_on(world, cid, [point_marker(KILL_APART[cid][0], 4.0)], j, n, qid, role,
                                     'objective %d has no marker in this world: %s: guess' % (o['ID'], KILL_APART[cid][1]), respawn)
                        else:
                            point = (giver_pos[0] + 6.0, giver_pos[1], giver_pos[2]) if n == 1 else (giver_pos[0], giver_pos[1], giver_pos[2])
                            place_on(world, cid, [point_marker(point, 20.0)], j, n, qid, role,
                                     'objective %d has no marker: around the quest giver %d: guess' % (o['ID'], giver_cid), respawn)
        return len(out) - before

    # Chain quests whose giver is also their receiver and has no spawn in the world (the capture
    # never saw the NPC: "Mender Bender" 6306 and "Save the Keepers" 6304 of Queen Myala Everstar):
    # the NPC stands at the quest's receiver location, the client's own pointer to where it is
    # handed in. Only quests that follow another quest (Quest2 preq_quest0) in a levelling zone.
    zone_rows = {z['id']: z for z in load('zones.json')}

    def zone_family(zid):
        seen = 0
        while zid in zone_rows and seen < 12:
            n = texts.get(str(zone_rows[zid]['name_text_id']))
            if n in LEVELLING_ZONES:
                return n
            zid = zone_rows[zid].get('parent_zone_id')
            seen += 1
        return None

    global _zone_family
    _zone_family = zone_family

    def sweep_zone_family(zid):
        """The audit's zone family: the levelling zones and the capital cities it covers."""
        seen = 0
        while zid in zone_rows and seen < 12:
            n = texts.get(str(zone_rows[zid]['name_text_id']))
            if n in LEVELLING_ZONES or n in CAPITAL_ZONES:
                return n
            zid = zone_rows[zid].get('parent_zone_id')
            seen += 1
        return None

    def quest_in_sweep_scope(qid, q):
        """Is the quest one the coverage sweep covers? (own zone, or a giver/receiver spawn area.)"""
        if sweep_zone_family(q.get('worldZoneId') or 0) is not None:
            return True
        for cid in givers.get(qid, []) + receivers.get(qid, []):
            for _world, area in spawn_areas.get(cid, []):
                if sweep_zone_family(area) is not None:
                    return True
        return False

    recv_of = collections.defaultdict(set)
    for cid, c in creatures.items():
        for q in ids_of(c, 'questIdReceive'):
            recv_of[q].add(cid)
    for world in WORLDS:
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or not faction_ok(q, world) or q['type'] == 5
                    or repeats(q) or not q.get('preq_quest0') or zone_family(q.get('worldZoneId') or 0) is None):
                continue
            gs = [g for g in givers.get(qid, []) if g in recv_of[qid] and g in creatures and g not in TRAINING_ROOM]
            loc = wl.get(q.get('WorldLocation2IdReceiver', 0))
            if not gs or not loc or loc['worldId'] != world or any(g in spawned_ids[world] or g in any_spawned for g in givers.get(qid, [])):
                continue
            place_on(world, gs[0], [loc], 0, 1, qid, 'giver',
                     'quest %d giver is its receiver and has no spawn: at the receiver location (WorldLocation2 %d), after quest %d' % (qid, loc['ID'], q['preq_quest0']), 0)

    # Givers, receivers and objective targets no capture ever saw (#308). The static audit names
    # them by code (`giver_no_spawn`, `receiver_no_spawn`, `target_no_spawn`); here they are found
    # the same way: a creature of a levelling quest that has no spawn anywhere. Each is placed from
    # the client's own pointer, in this order:
    #
    #   * a receiver: the quest's receiver location;
    #   * a giver: the receiver location of the quest it is given after (the chain rule above),
    #     else the quest's own receiver location when the giver is the receiver too, else the first
    #     objective's map marker;
    #   * an objective target: the objective's map markers, spread over the marker's radius when it
    #     needs several (the `count`);
    #   * a path mission target: the mission's own location (PathMission worldLocation2Id00-03).
    #
    # Nothing is guessed: a creature with none of these is listed as unplaced with its reason.
    spawn_worlds = set(z['world_id'] for z in json.load(open(DATA + 'creature_spawns.json'))['zone_spawns'])
    # An instance with a spawn file of its own (instances/*.json: the Exile arkship, the New
    # Player Experience) is placed there, by hand; a designed spawn would stand beside it.
    instance_worlds = set()
    for f in sorted(os.listdir(DATA + 'instances')):
        if f.endswith('.json'):
            instance_worlds.add(json.load(open(DATA + 'instances/' + f)).get('world_id'))
    spawn_worlds -= instance_worlds
    unplaced = []

    def receiver_locations_anywhere(q):
        locs = [wl.get(q.get('WorldLocation2IdReceiver', 0))]
        locs += [wl.get(q.get('worldLocation2IdAltReceiver0%d' % i, 0)) for i in range(3)]
        return [w for w in locs if w]

    def zone_root(zid):
        seen = 0
        while zid in zone_rows and zone_rows[zid].get('parent_zone_id') in zone_rows and seen < 12:
            zid = zone_rows[zid]['parent_zone_id']
            seen += 1
        return zid if zid in zone_rows else None

    # The worlds each top-level WorldZone has captured spawns in (Wilderrun: 22; Grimvault and Malgrave: 1061;
    # Farside and Arcterra: none).
    root_worlds = collections.defaultdict(set)
    for _cid, _areas in spawn_areas.items():
        for _w, _area in _areas:
            if zone_root(_area):
                root_worlds[zone_root(_area)].add(_w)

    def guess_beside_giver(q, world, role, elsewhere):
        """May a unit of quest `q` with no place of its own in `world` be guessed beside or round its giver there?

        Up to UNGATED_LEVEL, as in 1.1: yes. Above it the guess is refused when the quest has a place of its own in
        another world (`elsewhere`: a receiver location; an objective's markers are handled by the caller). Above
        BAND_1_1_LEVEL it is also refused when the giver's world is not one the quest's own places (its receiver
        locations and objective markers) lie in or its zone has captured spawns in (a capital's spaceport
        giver of a Farside, Arcterra or Grimvault quest: "Report to Walker's Landing" 8730, given at Spaceport Horizon
        in Thayd, is handed in on Farside, and a receiver guessed beside the giver then gave the next Farside quest
        there, and so on through the chain), and for a kill target (a hostile ringed round the giver attacks the players
        who come to it: Captain Thokov of 3770 needed `KILL_APART`). Such a unit is listed unplaced instead."""
        if q['conLevel'] <= UNGATED_LEVEL:
            return True
        if elsewhere:
            return False
        if q['conLevel'] <= BAND_1_1_LEVEL:
            return True
        if role == 'kill':
            return False
        own = {w['worldId'] for w in receiver_locations_anywhere(q)} | {m['worldId'] for o in quest_objectives(q) for m in markers(o)}
        return world in own | root_worlds.get(zone_root(q.get('worldZoneId') or 0), set())

    def receiver_locations(q):
        locs = [wl.get(q.get('WorldLocation2IdReceiver', 0))]
        locs += [wl.get(q.get('worldLocation2IdAltReceiver0%d' % i, 0)) for i in range(3)]
        return [w for w in locs if w and w['worldId'] in spawn_worlds]

    def objective_markers(o):
        return [w for w in markers(o) if w['worldId'] in spawn_worlds]

    def first_objective_markers(q):
        for o in quest_objectives(q):
            ms = objective_markers(o)
            if ms:
                return ms
        return []

    def in_instance(q):
        # The quest's own pointers lead into an instance whose spawn file places its creatures.
        locs = [wl.get(q.get('WorldLocation2IdReceiver', 0))]
        locs += [w for o in quest_objectives(q) for w in markers(o)]
        return any(w and w['worldId'] in instance_worlds for w in locs)

    def mark_unplaced(cid, role, quest_id, reason):
        if role != 'path' and quest_id in quests and in_instance(quests[quest_id]):
            return
        unplaced.append({'creature_id': cid, 'role': role, 'quest_id': quest_id, 'reason': reason})

    def zone_inside(area, zone_id):
        """Is WorldZone `area` `zone_id` or one of its descendants (through parent_zone_id)?"""
        seen = 0
        while area in zone_rows and seen < 12:
            if area == zone_id:
                return True
            area = zone_rows[area].get('parent_zone_id')
            seen += 1
        return area == zone_id

    def freed_from_markers(q, o):
        """Where a kill target with no marker stands when the quest first has the player free it: the
        spot of the unit the earlier "free X from Y" objective (type 12, `data` the holder Y) names, as
        a point marker. Report 167: Maintaining One's Honor 3166 has the player open Mercenary Prison
        Cage 9885 and then slay Firewalker Jarrok 9799, who has no spawn and no marker of his own."""
        out_markers = []
        for o2 in quest_objectives(q):
            if o2['ID'] == o['ID'] or o2.get('type') != 12 or o2.get('data') not in creatures:
                continue
            for world in sorted(spawn_worlds):
                for pos in live_in_world[world].get(o2['data'], [])[:1]:
                    w = point_marker(tuple(pos))
                    w['worldId'] = world
                    w['_freed'] = o2['data']
                    out_markers.append(w)
        return out_markers[:1]

    def place_missing_creatures():
        before = len(out)
        # The audit names a quest when *none* of the creature it needs has a spawn, not when one
        # of several is missing: only then is there nothing in the world to use.
        def none_spawned(ids):
            return not any(i in any_spawned or i in designed_ids for i in ids)

        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q)
                    or (q.get('flags', 0) & 0x80000)):
                continue
            recv_locs = receiver_locations(q)
            if qid not in EXTRA_QUESTS and not quest_in_sweep_scope(qid, q):
                continue
            first_markers = first_objective_markers(q)

            # Receivers: the quest's receiver location.
            qrec = [c for c in receivers.get(qid, []) if c in creatures and c not in TRAINING_ROOM]
            if qrec and none_spawned(qrec):
                if recv_locs:
                    # (One of them, `receiver_for`: the receivers are alternatives.)
                    w = recv_locs[0]
                    place_on(w['worldId'], receiver_for(qid, qrec), [w], 0, 1, qid, 'receiver',
                             'quest %d receiver location (WorldLocation2 %d)' % (qid, w['ID']), 0)
                else:
                    elsewhere = receiver_locations_anywhere(q)
                    for cid in qrec:
                        mark_unplaced(cid, 'receiver', qid,
                                      'receiver location WorldLocation2 %d is in world %d, which the server does not spawn'
                                      % (elsewhere[0]['ID'], elsewhere[0]['worldId']) if elsewhere
                                      else 'no receiver location in Quest2, and no other source row')

            # Givers: the chain location, the same-creature receiver location, else the first marker.
            qgiv = [c for c in givers.get(qid, []) if c in creatures and c not in TRAINING_ROOM]
            if qgiv and none_spawned(qgiv):
                for cid in qgiv:
                    if cid in designed_ids:
                        continue
                    preq = quests.get(q.get('preq_quest0') or 0)
                    plocs = receiver_locations(preq) if preq else []
                    if plocs:
                        w = plocs[0]
                        place_on(w['worldId'], cid, [w], 0, 1, qid, 'giver',
                                 'quest %d giver at the receiver location of the quest it follows, %d (WorldLocation2 %d)' % (qid, preq['ID'], w['ID']), 0)
                    elif cid in receivers.get(qid, []) and recv_locs:
                        w = recv_locs[0]
                        place_on(w['worldId'], cid, [w], 0, 1, qid, 'giver',
                                 'quest %d giver is its receiver and has no spawn: at the receiver location (WorldLocation2 %d)' % (qid, w['ID']), 0)
                    elif first_markers:
                        place_on(first_markers[0]['worldId'], cid, [first_markers[0]], 0, 1, qid, 'giver',
                                 'quest %d giver at the first objective marker (WorldLocation2 %d)' % (qid, first_markers[0]['ID']), 0)
                    else:
                        mark_unplaced(cid, 'giver', qid, 'no quest it follows with a receiver location, not its own receiver, no objective marker')

            # Objective targets: the objective's markers.
            for o in quest_objectives(q):
                role, ids = targets(o)
                if not role or not ids:
                    continue
                ids = [i for i in dict.fromkeys(ids) if i in creatures and i not in TRAINING_ROOM]
                if ids and not none_spawned(ids) and none_spawned(usable(role, ids)):
                    # Only look-alikes that cannot be activated stand (`usable`): place the members that can.
                    ids = usable(role, ids)
                elif not ids or not none_spawned(ids):
                    continue
                ids = [i for i in ids if i not in designed_ids]
                if not ids:
                    continue
                mk = target_markers(o, role, ids, spawn_worlds)
                if not mk and q['conLevel'] > BAND_1_1_LEVEL and not markers(o):
                    mk = direction_markers(o, spawn_worlds)
                if not mk and role == 'kill':
                    mk = freed_from_markers(q, o)
                if not mk:
                    for cid in ids:
                        if role == 'kill' and cid in bosses:
                            continue  # stands in its instance
                        mark_unplaced(cid, role, qid, 'objective %d has no map marker in a world the server spawns' % o['ID'])
                    continue
                count = max(o.get('count', 1), 1) if role != 'talk' else 1
                n = max(min(count, MAX_SPAWNS_PER_OBJECTIVE), len(ids)) if role != 'talk' else len(ids)
                respawn = 0 if role == 'talk' else RESPAWN_MS
                if place_hiding(mk[0]['worldId'], o, role, ids, [m for m in mk if m['worldId'] == mk[0]['worldId']], n, qid, respawn):
                    continue
                for j in range(n):
                    cid = ids[j % len(ids)]
                    place_on(mk[j % len(mk)]['worldId'], cid, mk, j, n, qid, role,
                             lambda m, o=o, role=role, n=n: objective_label(o, role, n, m), respawn,
                             repeat='_direction' in mk[0])
        return len(out) - before

    # A placed quest giver offers quests of its own, whose receivers and targets
    # may be missing too: go on until nothing new is placed.
    for _ in range(6):
        if one_pass() == 0:
            break

    # The quest creatures no placed giver reaches (the audit's `giver_no_spawn`,
    # `receiver_no_spawn` and `target_no_spawn`): place them now, and let another pass
    # give the givers just placed a chance to offer their own quests' targets.
    place_missing_creatures()
    for _ in range(6):
        if one_pass() == 0:
            break

    # The giver must stand in the zone the quest's accept prerequisite names (#qzc). A quest
    # can be offered in more than one zone (the Crimson Isle and Levian Bay copies of the same
    # quest, which exclude each other): its giver's spawn in the other zone leaves the player
    # unable to meet an InSubZone (type 26, Equal) condition on the zone the copy is in. When
    # none of a quest's givers has a spawn (captured or designed) whose WorldZone is Z or inside
    # Z, each giver that lacks one gets a second spawn inside Z: at the quest's receiver
    # location (when the giver is the receiver too), else at the receiver location of the quest
    # it follows, else at the quest's first objective marker there; with none of those, the
    # giver is listed unplaced. The client's Prerequisite rows are read like the other tables
    # (prerequisites.json).
    def prerequisite_zones(q):
        p = prerequisites.get(q.get('prerequisiteId') or 0)
        if not p:
            return []
        return list(dict.fromkeys(
            p.get('value%d' % i) for i in range(3)
            if p.get('prerequisiteTypeId%d' % i) == 26 and p.get('prerequisiteComparisonId%d' % i) == 1 and p.get('value%d' % i)))

    def giver_spawn_areas(cid):
        # The captured spawns and the designed ones this run has made so far, per world.
        return list(spawn_areas.get(cid, [])) + [(e['world_id'], e['area_id']) for e in out if e['creature_id'] == cid]

    def place_zone_givers():
        before = len(out)
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q)
                    or (q.get('flags', 0) & 0x80000) or not quest_in_sweep_scope(qid, q)):
                continue
            qgiv = [c for c in givers.get(qid, []) if c in creatures and c not in TRAINING_ROOM]
            if not qgiv:
                continue
            for zone in prerequisite_zones(q):
                if any(zone_inside(area, zone) for c in qgiv for _w, area in giver_spawn_areas(c)):
                    continue
                for cid in qgiv:
                    if any(zone_inside(area, zone) for _w, area in giver_spawn_areas(cid)):
                        continue
                    sources = []
                    recv = wl.get(q.get('WorldLocation2IdReceiver', 0))
                    if cid in receivers.get(qid, []) and recv and zone_inside(recv['worldZoneId'], zone):
                        sources.append((recv, 'at the receiver location (WorldLocation2 %d)' % recv['ID']))
                    preq = quests.get(q.get('preq_quest0') or 0)
                    if preq:
                        ploc = wl.get(preq.get('WorldLocation2IdReceiver', 0))
                        if ploc and zone_inside(ploc['worldZoneId'], zone):
                            sources.append((ploc, 'at the receiver location of the quest it follows, %d (WorldLocation2 %d)' % (preq['ID'], ploc['ID'])))
                    marker = next((m for o in quest_objectives(q) for m in markers(o) if zone_inside(m['worldZoneId'], zone)), None)
                    if marker:
                        sources.append((marker, 'at the first objective marker inside it (WorldLocation2 %d)' % marker['ID']))
                    if not sources:
                        mark_unplaced(cid, 'giver', qid, 'no place inside zone %d the accept prerequisite names' % zone)
                        continue
                    m, where = sources[0]
                    if m['worldId'] not in spawn_worlds:
                        # (Farside's Ravenous Ravine, 6154 and 6458: no spawns are made in that world)
                        mark_unplaced(cid, 'giver', qid, 'the place inside zone %d the accept prerequisite names is in world %d, '
                                      'which the server does not spawn' % (zone, m['worldId']))
                        continue
                    place_on(m['worldId'], cid, [m], 0, 1, qid, 'giver',
                             'quest %d giver inside WorldZone %d (accept prerequisite %d): %s' % (qid, zone, q['prerequisiteId'], where), 0)
        return len(out) - before

    place_zone_givers()

    # A receiver is in view at its quest's hand-in (report 35: the map's "1" is the quest's
    # receiver location). A quest's receiver may have been captured at another step of its
    # story, hundreds of metres from where this quest is handed in, or on another continent.
    # When none of a quest's receivers (captured live or designed) stands within VIEW_RANGE
    # (the 200 m the server sends units within) of any of its receiver locations, in that
    # location's world, the receiver the location is for (`receiver_for`) gets a second spawn
    # at the first one. A quest handed in over the communicator (Quest2 flags 0x0008) needs
    # no one there.
    VIEW_RANGE = 200.0
    escort_routes = json.load(open(DATA + 'escort_routes.json'))['escort_routes']
    escort_quests = {r['quest_id'] for r in escort_routes}

    # How close a receiver shown only for its quest's hand-in stands to the receiver location
    # (report 45, 94, 104, 111: "Waking Elderoot" 6302 is handed in at the espernetic interface, and
    # Elderoot himself stands 33 m off; the Mini Holo that appears at the location had no spawn).
    GATED_RANGE = 10.0

    # How close the nearest receiver of a quest must stand to the receiver location for the hand-in to
    # be where the marker says (report 158: Blood for Blood 3170 is handed in to Kezzia at the map's "1",
    # and she stands 110 m off, in the village: "Kezzia gone"). Further than this, the receiver the
    # location is for gets a second spawn at the marker (designed; the client's own pointer to the
    # hand-in), as for a receiver out of view.
    MARKER_RANGE = 50.0

    def receiver_in_view(rec, loc, within=VIEW_RANGE):
        world = loc['worldId']
        at = (loc['position0'], loc['position1'], loc['position2'])
        spots = [tuple(p) for cid in rec for p in live_in_world[world].get(cid, [])]
        spots += [tuple(e['position']) for e in out if e['world_id'] == world and e['creature_id'] in rec]
        return any(math.dist(p, at) <= within for p in spots)

    def gate_names_quest(cid, qid, depth=3):
        """Does Creature2 `cid`'s visibility prerequisite name quest `qid` (a Quest condition, type 6, or
        an objective state, type 43, directly or through the prerequisites it combines, type 11)?"""
        def walk(pid, d):
            p = prerequisites.get(pid or 0)
            if not p or d < 0:
                return False
            for i in range(5):
                t, o = p.get('prerequisiteTypeId%d' % i), p.get('objectId%d' % i)
                if t in (6, 43) and o == qid:
                    return True
                if t == 11 and walk(o, d - 1):
                    return True
            return False
        return walk(creatures[cid].get('prerequisiteIdVisibility'), depth)

    def in_scope_with_designed(qid, q):
        # The sweep's scope, counting the givers' and receivers' designed spawns too (a quest
        # with no zone of its own whose receiver this tool placed: Rookery Rumble 3664).
        return quest_in_sweep_scope(qid, q) or any(
            e['creature_id'] in givers.get(qid, []) + receivers.get(qid, []) and sweep_zone_family(e['area_id']) is not None
            for e in out)

    def escort_walks_to_hand_in(qid, loc):
        """Does quest `qid`'s escorted unit walk to the hand-in itself? Yes unless every walked route of the quest
        (an escort or a watch, which has a destination) ends further than MARKER_RANGE from the receiver location
        `loc`, or in another world. Deciphering the Unknown 6878: Calidor's walk ends at the Recombination
        Complex's door on the surface (spline 9681), and the quest is handed in inside the complex (WorldLocation2
        25375, zone 1696, 103 m below and 154 m from the walk's end, reached by the pad): reports 1014 and 1235
        found nobody at the marker."""
        walks = [r for r in escort_routes if r['quest_id'] == qid and r.get('destination')]
        if not walks:
            return True
        at = (loc['position0'], loc['position1'], loc['position2'])
        return any(r.get('world_id') == loc['worldId'] and math.dist(r['destination'], at) <= MARKER_RANGE
                   for r in walks)

    def place_far_receivers():
        before = len(out)
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q)
                    or (q.get('flags', 0) & 0x80000) or (q.get('flags', 0) & 0x0008)
                    or not in_scope_with_designed(qid, q)):
                continue
            qrec = [c for c in receivers.get(qid, []) if c in creatures and c not in TRAINING_ROOM]
            locs = receiver_locations(q)
            if not qrec or not locs:
                continue
            # An escort's receiver is the escorted unit, which walks to the hand-in itself: a second,
            # standing copy at the marker would show two of him (Deciphering the Unknown 6878's Calidor,
            # 112 m from the route, escort_test), so an escort quest keeps the 200 m view test. Only when the walk
            # ends at the hand-in, though (`escort_walks_to_hand_in`): 6878's ends at the complex's door, and the
            # hand-in is inside, where nobody stood (reports 1014, 1235).
            primary_loc = wl.get(q.get('WorldLocation2IdReceiver', 0))
            walks_there = primary_loc is None or escort_walks_to_hand_in(qid, primary_loc)
            reach = VIEW_RANGE if qid in escort_quests and walks_there else MARKER_RANGE
            # The hand-in the map marks is the quest's own receiver location (WorldLocation2IdReceiver);
            # an alternate receiver standing at an alternate location does not stand in for it (reports
            # on Positive Probability 5843: Preceptor Alpha 13746 waits at the alternate location 9796 in
            # the hub, 490 m away, and nobody at Mozyk Henge, 42622, where Golthox falls; 26070, the
            # Preceptor Alpha of this hand-in, had no spawn). The alternates count only when the quest's
            # own location is in no spawned world.
            primary = wl.get(q.get('WorldLocation2IdReceiver', 0))
            if primary is None and len(locs) > 1:
                # No receiver location of its own: each alternate is a hand-in (the client marks the one whose
                # prerequisiteIdAltReceiver0N holds), and a receiver at another alternate does not stand in for it
                # (Getting a Head 5863: Analyst Spector 47076 stands at 45847, where the marker points before 5868
                # is done, and nobody stood at 19617 or 19372, where it points after; reports 139, 305).
                shown = [c for c in qrec if not creatures[c].get('prerequisiteIdVisibility') or gate_names_quest(c, qid)]
                for w in locs:
                    if shown and not receiver_in_view(qrec, w, reach):
                        place_on(w['worldId'], receiver_for(qid, shown), [w], 0, 1, qid, 'receiver',
                                 'quest %d alternate receiver location (WorldLocation2 %d): no receiver of the quest within %d m of it'
                                 % (qid, w['ID'], reach), 0)
                continue
            at_alternate = any(receiver_in_view(qrec, w, reach) for w in locs)
            if primary in locs:
                locs = [primary]
            if any(receiver_in_view(qrec, w, reach) for w in locs):
                # Near the marker is not at the hand-in: a receiver the client shows only for this hand-in
                # (its visibility prerequisite names the quest) stands at the receiver location,
                # and the quest's other receiver standing some way off does not stand in for it.
                gated = [c for c in qrec if gate_names_quest(c, qid)]
                w = locs[0]
                if not gated or any(receiver_in_view(gated, w, GATED_RANGE) for w in locs):
                    continue
                place_on(w['worldId'], min(gated), [w], 0, 1, qid, 'receiver',
                         'quest %d receiver location (WorldLocation2 %d): the copy shown for this hand-in '
                         '(visibility prerequisite %d names the quest) has none within %d m of it'
                         % (qid, w['ID'], creatures[min(gated)].get('prerequisiteIdVisibility', 0), GATED_RANGE), 0)
                continue
            w = locs[0]
            # A quest whose receiver stands only at an alternate location gets, at its own location, a
            # receiver the client shows there: one with no visibility prerequisite, or one whose prerequisite
            # names the quest (Setting Up Camp 3671's Camp Icefury Deadeye Brightland 12959 shows only once
            # 3673 is done, and would stand there unseen), and none when there is no such receiver.
            shown = qrec
            if at_alternate:
                shown = [c for c in qrec if not creatures[c].get('prerequisiteIdVisibility') or gate_names_quest(c, qid)]
                if not shown:
                    continue
            place_on(w['worldId'], receiver_for(qid, shown), [w], 0, 1, qid, 'receiver',
                     'quest %d receiver location (WorldLocation2 %d): no receiver of the quest within %d m of it'
                     % (qid, w['ID'], MARKER_RANGE), 0)
        return len(out) - before

    place_far_receivers()

    # The copy of a unit a step is done on, which the capture never saw, stands at the step's map marker when the
    # copies it did see stand far from it. Against All Odds (6605): "Confront Toric Antevian" (objective 10314, marker
    # WorldLocation2 23470 in the Larallen Highlands) names Toric 30238, whom the capture has only at his command post
    # in Lightreach Mission, 500 m away; the objective's TargetGroup 3547 holds "Toric Antevian 2" (30949), the
    # Highlands copy, who gives the next quest 6606 and stood nowhere. Players found nobody at the marker (reports
    # 1005, 1006). The marker rules skip an objective once any of its units stands in the world; this one places a
    # TargetGroup member with no spawn anywhere that is another copy of a unit the capture saw (the same name) at the
    # first marker, when no unit of a talk or activation step on one unit (captured live or designed) stands within
    # MARKER_RANGE of a marker's area.
    def place_unseen_group_members():
        before = len(out)
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q) or (q.get('flags', 0) & 0x80000)
                    or not in_scope_with_designed(qid, q)):
                continue
            for o in quest_objectives(q):
                role, ids = targets(o)
                mk = objective_markers(o)
                tg = o.get('targetGroupIdRewardPane', 0)
                # A step on one unit (TalkTo 3, ActivateEntity 5, count 1): a checklist or a pile of loot carriers has
                # other rules (the top-up to count), and the copies of a named character are what this is about.
                if o['type'] not in (3, 5) or max(o.get('count', 1), 1) != 1 or not mk or not tg:
                    continue
                ids = [i for i in dict.fromkeys(ids) if i in creatures and i not in TRAINING_ROOM]
                unseen = [i for i in dict.fromkeys(members(tg)) if i in ids and i not in any_spawned and i not in designed_ids]
                seen_names = {name(i) for i in ids if i in any_spawned or i in designed_ids}
                # Only another copy of a unit the capture saw (the same name): the step's one character, standing elsewhere.
                unseen = [i for i in unseen if name(i) and name(i) in seen_names]
                if not unseen:
                    continue
                if any(receiver_in_view(ids, m, MARKER_RANGE + m['radius']) for m in mk):
                    continue
                m = mk[0]
                for cid in unseen:
                    place_on(m['worldId'], cid, [m], 0, 1, qid, role,
                             'objective %d marker WorldLocation2 %d: TargetGroup %d member with no spawn, no unit of the '
                             'objective within %d m of the marker' % (o['ID'], m['ID'], tg, MARKER_RANGE),
                             RESPAWN_MS if role == 'activate' and entity_type(creatures[cid]) else 0)
        return len(out) - before

    place_unseen_group_members()

    # A receiver the captures put high above the ground, where the player's client shows no floor
    # (Spatial Anomaly 5684: Researcher Zum stands 75 m above the terrain, 'No platform, no one to turn
    # the quest into', a client test on 2026-11-30): a second copy on the ground beside the ground place
    # the step completes at (designed; quest -> (WorldLocation2 of that place, metres east of it)). The
    # captured spawn stays; the hand-in works at either.
    GROUND_RECEIVERS = {5684: (24644, 3.0)}

    def place_ground_receivers():
        for qid, (loc_id, east) in sorted(GROUND_RECEIVERS.items()):
            w = wl.get(loc_id)
            qrec = [c for c in receivers.get(qid, []) if c in creatures]
            if not w or not qrec or qid not in quests:
                continue
            spot = point_marker((w['position0'] + east, w['position1'], w['position2']), 0.0, w['worldZoneId'])
            spot['worldId'] = w['worldId']
            place_on(w['worldId'], receiver_for(qid, qrec), [spot], 0, 1, qid, 'receiver',
                     'quest %d receiver on the ground (WorldLocation2 %d, %d m east): the receiver location '
                     'stands %d m above the terrain, where the client shows no floor: guess'
                     % (qid, loc_id, east, 75), 0)

    place_ground_receivers()

    # The unit a quest's teleporter step uses, missing from the capture, whatever the quest's level or zone (the
    # coverage test of objective_teleports.json fails while a teleporter step moves nobody): its own activate spell
    # moves the player, and it stands on one of its objective's QuestDirection locations, named here because the
    # direction's first entry is the way to the unit, not the unit (designed; creature -> (quest, objective,
    # WorldLocation2)). "Solid Gold Gangster" (8173, level 35, Murkmire: nothing captured): 'Enter the Transport
    # Ship' (42433, Spell4 42796 to WorldLocation2 34085 at the Lugwrench Loading Bay) is the way off Lady Lugwrench,
    # and the step's entry for the Main Corridor (zone 2315) points at 34087, 7.2 m from where the transport ship's
    # inbound teleport (Spell4 42795) lands, WorldLocation2 34086.
    TELEPORTER_UNITS = {42433: (8173, 15323, 34087)}
    TELEPORT_EFFECT = 0x41     # Spell4Effects Teleport: dataBits00 is the WorldLocation2
    spell_effects = collections.defaultdict(list)
    for x in load('Spell4Effects.json'):
        spell_effects[x.get('spellId')].append(x)

    def activate_spells(cid):
        return [s for s in (creatures[cid].get('spell4IdActivate0%d' % i, 0) for i in range(4)) if s] if cid in creatures else []

    def place_teleporter_units():
        for cid, (qid, oid, loc_id) in sorted(TELEPORTER_UNITS.items()):
            o, w = objectives.get(oid), wl.get(loc_id)
            d = directions.get((o or {}).get('questDirectionId', 0)) or {}
            entry = next((e for e in (direction_entries.get(d.get('questDirectionEntryId%02d' % i, 0)) for i in range(16))
                          if e and e['worldLocation2Id'] == loc_id), None)
            moves = [(s, x['dataBits00']) for s in activate_spells(cid) for x in spell_effects.get(s, [])
                     if x.get('effectType') == TELEPORT_EFFECT]
            if not (o and w and entry and cid in creatures and moves) or cid in any_spawned:
                continue
            spot = point_marker((w['position0'], w['position1'], w['position2']), 0.0, w['worldZoneId'])
            spot['worldId'] = w['worldId']
            place_on(w['worldId'], cid, [spot], 0, 1, qid, 'activate',
                     'objective %d (teleporter step) has no marker: QuestDirection %d entry %d for zone %d, '
                     'WorldLocation2 %d; the unit\'s own Spell4 %d teleports to WorldLocation2 %d'
                     % (oid, d['ID'], entry['ID'], entry['worldZoneId'], loc_id, moves[0][0], moves[0][1]), 0)

    place_teleporter_units()

    # Soldier holdouts whose beacon (the unit the player presses F on to start the
    # event) the captures lack: the beacon stands at the mission's location
    # (PathMission target data: WorldLocation2 of the holdout), quest_id 0. In any world
    # the server spawns (Grimvault's Terrible Tremors 3224 and Disturbed Wildlife 2512 are in
    # 1061), but not for a holdout with nothing to fight (no wave names a creature).
    holdouts = json.load(open(DATA + 'path_mission_targets.json')).get('holdouts', {})
    for mid in sorted(holdouts, key=int):
        h = holdouts[mid]
        world = h['location']['world']
        beacons = [b for b in h.get('beacons', []) if b in creatures]
        if world not in spawn_worlds or not beacons or any(b in spawned_ids[world] for b in beacons):
            continue
        if not h.get('boss') and not any(n for wave in h.get('waves', []) for _cid, n in wave.get('spawns', [])):
            continue
        w = wl.get(h['location'].get('id', 0)) or {}
        center = tuple(h['location']['position'])
        place_on(world, beacons[0], [point_marker(center, 0.0, w.get('worldZoneId', 0))], 0, 1, 0, 'beacon',
                 'holdout path mission %s beacon at the mission location (WorldLocation2 %s)' % (mid, h['location'].get('id')), 0)

    # Path mission targets the captures lack (audit `path_no_spawn`): Assassinate, Demolition,
    # Rescue and SWAT (their target row names the creatures) and Explorer ActivateChecklist
    # (PathExplorerActivate). The mission's own location rows (PathMission worldLocation2Id00-03)
    # are where the client draws the mission; several targets spread over them. Only the missions
    # of the sweep's zones (its episodes' WorldZone), as the audit covers.
    path_mission_rows = {m['ID']: m for m in load('path_missions.json')}
    path_episodes = {e['ID']: e for e in load('path_episodes.json')}
    path_targets = {
        4: {t['ID']: t for t in load('PathSoldierAssassinate.json')},
        7: {t['ID']: t for t in load('PathSoldierSWAT.json')},
        5: {t['ID']: t for t in load('PathSoldierActivate.json')},
        6: {t['ID']: t for t in load('PathSoldierActivate.json')},
        17: {t['ID']: t for t in load('PathExplorerActivate.json')},
    }
    for mid in sorted(path_mission_rows):
        m = path_mission_rows[mid]
        table = path_targets.get(m['pathMissionTypeEnum'])
        if not table:
            continue
        row = table.get(m['objectId'])
        if not row:
            continue
        episode = path_episodes.get(m.get('pathEpisodeId'))
        if not episode or sweep_zone_family(episode.get('worldZoneId') or 0) is None:
            continue
        locs = [wl.get(m.get('worldLocation2Id0%d' % i, 0)) for i in range(4)]
        locs = [w for w in locs if w and w['worldId'] in spawn_worlds]
        ids = list(dict.fromkeys([row.get('creature2Id', 0)] + members(row.get('targetGroupId', 0))))
        ids = [i for i in ids if i in creatures and i not in TRAINING_ROOM]
        if not ids or any(i in any_spawned or i in designed_ids for i in ids):
            continue
        ids = [i for i in ids if i not in designed_ids]
        if not ids:
            continue
        if not locs:
            for cid in ids:
                mark_unplaced(cid, 'path', mid, 'path mission %d has no location in a world the server spawns' % mid)
            continue
        count = max(row.get('count', 1), 1)
        n = max(min(count, MAX_SPAWNS_PER_OBJECTIVE), len(ids))
        for j in range(n):
            cid = ids[j % len(ids)]
            place_on(locs[j % len(locs)]['worldId'], cid, locs, j, n, 0, 'kill' if m['pathMissionTypeEnum'] in (4, 7) else 'activate',
                     lambda w, mid=mid, row=row, n=n: 'path mission %d location WorldLocation2 %d (%s of %d)' % (mid, w['ID'], row.get('count'), n),
                     RESPAWN_MS if m['pathMissionTypeEnum'] in (4, 7) else 0)

    # Soldier missions (Assassinate 4, Demolition 5, Rescue 6, SWAT 7) whose beacon (Creature2.pathMissionIdSoldier,
    # the unit the player presses F on to take the mission) the captures lack: the beacon stands at the mission's
    # first location (PathMission worldLocation2Id00), as the captured ones do (134 captured beacons: within 0.3 m
    # of it for half, 1.0 m for nine in ten). Without a beacon the mission never starts.
    soldier_missions = json.load(open(DATA + 'path_mission_targets.json')).get('soldier_missions', {})
    for mid in sorted(soldier_missions, key=int):
        m = path_mission_rows.get(int(mid))
        w = wl.get((m or {}).get('worldLocation2Id00', 0))
        beacons = [b for b in soldier_missions[mid].get('beacons', []) if b in creatures]
        if not m or not w or w['worldId'] not in spawn_worlds or not beacons:
            continue
        episode = path_episodes.get(m.get('pathEpisodeId'))
        if not episode or sweep_zone_family(episode.get('worldZoneId') or 0) is None:
            continue
        if any(b in spawned_ids[w['worldId']] or b in designed_ids for b in beacons):
            continue
        place_on(w['worldId'], beacons[0], [w], 0, 1, 0, 'beacon',
                 'path mission %s beacon at the mission location (WorldLocation2 %d)' % (mid, w['ID']), 0)

    # Activation objectives need `count` distinct units (a unit counts once until it
    # respawns). The capture and the rules above may leave fewer live units than count;
    # top the objective up on its own markers until it has count of them (at most
    # MAX_SPAWNS_PER_OBJECTIVE; a longer count is covered by the respawn). Group members
    # with no spawn yet go first, then members repeat in order. A top-up of a member that
    # already stands nearby is allowed (the 1 m check still keeps units apart); the
    # 40 m spacing only keeps unrelated units from piling up. A kill objective is topped
    # up the same way, but only in an area the capture never saw a creature in, and
    # counting only the units on its markers (report 50: "Kill Skeech", 9027).
    def in_marker_area(p, mk):
        return any(math.dist(tuple(p), (m['position0'], m['position1'], m['position2'])) <= m['radius'] + NEARBY
                   for m in mk if m['worldId'] == mk[0]['worldId'])

    def top_up_label(o, count, m):
        if '_captured' in m:
            return ('top-up to count %d for objective %d, which has no marker or direction: beside the captured spawn of %d: guess'
                    % (count, o['ID'], m['_captured']))
        if '_direction' in m:
            return ('top-up to count %d for objective %d (QuestDirection %d entry %d, WorldLocation2 %d)'
                    % (count, o['ID'], m['_direction'][0], m['_direction'][1], m['ID']))
        return 'top-up to count %d for objective %d (marker WorldLocation2 %d)' % (count, o['ID'], m['ID'])

    # Top-ups placed by hand where the ring round the marker is not floor: objective -> [(position, where)],
    # one unit per spot, in order. A cave marker's ring has no data saying it is walkable; each spot here
    # stands 1.5 m from a unit the capture saw there, at its height, towards another captured unit, and no
    # two share one. Rescue Exile Prisoners (3668, objective 4745): players found the three Imprisoned
    # Survivors (14124) of the 12 m ring round marker 8858 inside the walls of Coldburrow Cavern (production
    # reports 73, 81, 223). The capture has two prisoners; deeper in the cave no captured unit gives the
    # floor's height. The cave walls are model geometry no table here holds, so only a client visit
    # confirms a spot.
    TOP_UP_SPOTS = {
        4745: [
            ((4921.3, -709.1, -5671.4), 'Skeech Scratcher 11910 at (4919.9, -709.1, -5670.8)'),
            ((4899.6, -709.5, -5684.1), 'Xenobite 15728 at (4899.3, -709.5, -5682.6)'),
            ((4930.4, -709.2, -5675.5), 'Xenobite Egg 12836 at (4931.8, -709.2, -5676.1)'),
        ],
    }

    # An activation top-up goes first to the objective's markers that hold the fewest of its
    # units (captured or placed), so no marker the client draws is left empty while another
    # gets a unit it does not need. Production report 829, Risky Riches (7005): "Dig beneath
    # Loose Rocks" (12793, count 8) has three markers; the capture has six rocks, none within
    # 78 m of the middle marker's centre (WorldLocation2 25432, radius 80), and the two top-ups
    # went to the other two markers in turn, which already held their captured rocks.
    # `mk` is returned in that order, turned so the unit at slot `base` (the first top-up,
    # `marker_slot` takes marker `slot % len`) lands on the emptiest marker. Stable: equal
    # markers keep the client's order.
    def emptiest_first(mk, ids, base):
        if len(mk) < 2:
            return mk
        world = mk[0]['worldId']
        units = [p for i in ids for p in live_in_world[world].get(i, []) + placed[(world, i)]]

        def held(m):
            c = (m['position0'], m['position1'], m['position2'])
            return sum(1 for p in units if math.dist(tuple(p), c) <= m['radius'])

        ranked = sorted(mk, key=held)
        k = base % len(ranked)
        return ranked[-k:] + ranked[:-k] if k else ranked

    def place_top_ups():
        before = len(out)
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q)
                    or (q.get('flags', 0) & 0x80000)):
                continue
            if qid not in EXTRA_QUESTS and not quest_in_sweep_scope(qid, q):
                continue
            for o in quest_objectives(q):
                role, ids = targets(o)
                if role not in ('activate', 'kill') or not ids:
                    continue
                count = max(o.get('count', 1), 1)
                if count <= 1:
                    continue
                ids = [i for i in dict.fromkeys(ids) if i in creatures and i not in TRAINING_ROOM]
                if not ids:
                    continue
                target = min(count, MAX_SPAWNS_PER_OBJECTIVE)
                mk = target_markers(o, role, ids, spawn_worlds)
                if role == 'kill':
                    # A kill objective is topped up only in an area the capture never saw a creature
                    # in (no captured NonPlayer spawn on its markers: elsewhere the capture's density
                    # is retail's), counting the designed units of its targets there.
                    if not mk:
                        continue
                    world = mk[0]['worldId']
                    if any(in_marker_area(p, mk) for p in captured_creatures[world]):
                        continue
                    needed = target - sum(1 for i in ids for p in placed[(world, i)] if in_marker_area(p, mk))
                else:
                    needed = target - sum(live_count(i) for i in ids)
                if needed <= 0:
                    continue
                if not mk and role == 'activate':
                    # No marker and no direction: the one place the client data does give is the
                    # capture's own spawn of a target (the first, in a world the server spawns).
                    for i in ids:
                        for w in sorted(spawn_worlds):
                            if live_in_world[w].get(i):
                                mk = [dict(point_marker(live_in_world[w][i][0], 20.0), worldId=w, _captured=i)]
                                break
                        if mk:
                            break
                if not mk:
                    fresh = [i for i in ids if live_count(i) == 0] or ids[:1]
                    for cid in fresh:
                        mark_unplaced(cid, role, qid, 'objective %d needs a top-up to %d but has no map marker in a world the server spawns' % (o['ID'], count))
                    continue
                # Members with no spawn yet first, then the rest in order.
                ordered = [i for i in ids if live_count(i) == 0] + [i for i in ids if live_count(i) > 0]
                if o['ID'] in TOP_UP_SPOTS:
                    m0 = mk[0]
                    for j, (spot, where) in enumerate(TOP_UP_SPOTS[o['ID']][:needed]):
                        point = dict(point_marker(spot, 0.0, m0.get('worldZoneId', 0)), worldId=m0['worldId'])
                        place_on(m0['worldId'], ordered[j % len(ordered)], [point], 0, 1, qid, role,
                                 '%s: 1.5 m from the captured %s, not on the ring players found inside the cave walls: guess' % (top_up_label(o, count, m0), where),
                                 RESPAWN_MS, repeat=True)
                    continue
                # Ring slots the rules above already used for this objective (one unit of
                # each member placed so far); the top-up continues after them so it does
                # not land on the same spot and drop a unit to the 1 m check.
                base = sum(designed_counts[i] for i in ids)
                if role == 'activate':
                    mk = emptiest_first(mk, ids, base)
                attempts = 0
                added = 0
                # A taken ring slot moves on to the next slot of the same marker (place_on),
                # and a few tries beyond the units cover a marker already full of spawns.
                while added < needed and attempts < needed * 4 + PLACE_ATTEMPTS:
                    cid = ordered[attempts % len(ordered)]
                    if place_on(mk[0]['worldId'], cid, mk, base + attempts, target, qid, role,
                                lambda m, o=o, count=count: top_up_label(o, count, m), RESPAWN_MS, repeat=True):
                        added += 1
                    attempts += 1
        return len(out) - before

    place_top_ups()

    # One entry per creature in one role and quest: the first reason (the older rule)
    # says why the world data has no spawn; the top-up reason is only added when the
    # objective had none either.
    seen_unplaced = set()
    deduped = []
    for u in unplaced:
        key = (u['creature_id'], u['role'], u['quest_id'])
        if key not in seen_unplaced:
            seen_unplaced.add(key)
            deduped.append(u)
    unplaced = deduped

    # Instance entrances no capture saw. First the training room's (71103, "Combat Training Room
    # Teleporter - Dominion Tanking": the world database has 71122, its Healing sibling, at both
    # M.A.C. givers like the Exile pair, but nothing of it). The instance definition
    # (instances/*.json) lists the entrance without a position; the creature's visibility
    # prerequisite names the quests that show it (QuestState, type 6: 10037 and 10069), and an
    # objective of each quest has a QuestDirection whose location in the entrance's world is where
    # the client's own arrow sends the player: the teleporter stands there, one for each quest, as
    # the sibling stands at both M.A.C. givers (about 9 units from the arrow).
    # The Drusera micro instances' portals are placed the same way: each is shown on its two quests only.
    def place_training_entrances():
        for f in sorted(os.listdir(DATA + 'instances')):
            if not f.endswith('.json'):
                continue
            doc = json.load(open(DATA + 'instances/' + f))
            for e in [e for i in doc.get('instances', [doc]) for e in i.get('entrances', [])]:
                cid, world = e.get('creature_id'), e.get('world_id')
                if (e.get('kind') != 'open_world_portal' or e.get('position') or cid not in creatures
                        or creatures[cid].get('CreationTypeEnum') != INSTANCE_PORTAL or in_world[world].get(cid)):
                    continue
                noun = 'training room entrance' if cid in TRAINING_ENTRANCES else 'instance entrance'
                prereq = prerequisites.get(creatures[cid].get('prerequisiteIdVisibility') or 0) or {}
                shown_by = sorted(prereq['objectId%d' % i] for i in range(3)
                                  if prereq.get('prerequisiteTypeId%d' % i) == 6 and prereq.get('objectId%d' % i) in quests)
                # An entrance that names its quest (one portal per faction) is read from that quest.
                if e.get('quest_id') in shown_by:
                    shown_by = [e['quest_id']]
                placed_any = False
                for qid in shown_by:
                    markers_of = [(o, m) for o in quest_objectives(quests[qid]) for m in direction_markers(o, {world})]
                    if not markers_of:
                        continue
                    o, m = markers_of[0]
                    point = point_marker((m['position0'], m['position1'], m['position2']), 0.0, m.get('worldZoneId', 0))
                    placed_any = place_on(
                        world, cid, [point], 0, 1, qid, 'entrance',
                        'quest %d shows this %s (Creature2 prerequisiteIdVisibility %d); its objective %d has QuestDirection %d, '
                        'whose location in world %d (WorldLocation2 %d) is where the client points the player; the world database has no object spawn of it'
                        % (qid, noun, creatures[cid]['prerequisiteIdVisibility'], o['ID'], m['_direction'][0], world, m['ID']), 0) or placed_any
                if not placed_any:
                    unplaced.append({'creature_id': cid, 'role': 'entrance', 'quest_id': 0,
                                     'reason': 'no quest direction in world %d leads to this %s' % (world, noun)})

    place_training_entrances()

    # Quest portals of the Simple kind (Creature2 CreationTypeEnum 10) that no capture saw (`portal_link`,
    # bez-933: "Occasionally, Power Uncorrupts" 9068, its Harmonious Portal 59643, a prompt with no activate
    # spell). Restricted to what can be checked: a Simple unit whose description says "Portal" and names one
    # quest (Q<id>), in no captured world, placed on the first marker of that quest's teleporter step (an
    # objective whose text says to use, enter or take a portal, as tools/objective_teleports reads them) in
    # the step's world. The unit stands where the step stands; where the portal leads is the objective_teleports
    # entry for the unit (the location its step's text links). Returns the placed units as (unit, quest, step).
    PORTAL_STEP = re.compile(r"\b(use|take|enter|go through|step onto|step on|ride|launch|activate)\b[^.]{0,40}?"
                             r"\b(teleporters?|transporter|portal|teleport pad|transport ship)\b", re.I)

    def place_quest_portals():
        placed = []
        for cid, c in sorted(creatures.items()):
            desc = c.get('description') or ''
            named = re.search(r'\bQ(\d{3,5})\b', desc)
            if c.get('CreationTypeEnum') != 10 or not named or not re.search(r'portal', desc, re.I):
                continue
            if any(in_world[w].get(cid) for w in in_world):
                continue
            qid = int(named.group(1))
            if qid not in quests:
                continue
            for o in quest_objectives(quests[qid]):
                plain = re.sub(r'<[^>]+>', '', texts.get(str(o.get('localizedTextIdFull') or 0)) or '')
                marker = wl.get(o.get('worldLocationsIdIndicator00') or 0)
                if not marker or not PORTAL_STEP.search(plain):
                    continue
                if place_on(marker['worldId'], cid, [marker], 0, 1, qid, 'exit',
                            'quest %d step %d ("%s") says to use the portal, Creature2 %d (CreationTypeEnum 10, '
                            'a prompt with no activate spell), which no capture has; it stands on the step\'s marker '
                            'WorldLocation2 %d' % (qid, o['ID'], plain.strip()[:80], cid, marker['ID']), 0):
                    placed.append((cid, qid, o['ID']))
                break
        return placed

    quest_portals = place_quest_portals()
    print('portal_link: %d unit(s) placed: %s' % (len(quest_portals), quest_portals), file=sys.stderr)

    # A creature none of the client's rows places, where Jabbithole's users saw it for that quest
    # (jabbithole_positions.json, tools/ground_truth/jabbithole_positions.py: the median of its
    # sightings in that world, all within the file's `spread`). Provenance reference.
    def place_sighted():
        path = DATA + 'jabbithole_positions.json'
        if not os.path.exists(path):
            return
        doc = json.load(open(path))
        sighted = {(e['creature_id'], e['quest_id']): e for e in doc['positions']}
        still = []
        for u in unplaced:
            e = sighted.get((u['creature_id'], u['quest_id']))
            if e and u['creature_id'] in creatures and place(
                    e['world_id'], u['creature_id'], tuple(e['position']), 0, u['quest_id'], u['role'],
                    "Jabbithole's database (its users' copy): the median of %d sightings of the creature in world %d, "
                    'all within %d units (Jabbithole creature %s)' % (
                        e['sightings'], e['world_id'], doc['spread'], ', '.join(map(str, e['jabbithole_creatures']))),
                    RESPAWN_MS if u['role'] in ('kill', 'activate') else 0, provenance='reference'):
                continue
            still.append(u)
        unplaced[:] = still

    place_sighted()

    # The objects a challenge counts (its reward pane's units) that the captures lack, at each place
    # Jabbithole's users saw one (tools/ground_truth/jabbithole_challenge_units.py): the roses of
    # Picking the Desert Rose 552, the shinies of Tunnel Vision 472, and the creatures a Combat challenge
    # has its players fight (role kill). One spawn per sighting; they stand closer than NEARBY, so each
    # is a repeat.
    def place_challenge_units():
        path = DATA + 'jabbithole_challenge_units.json'
        if not os.path.exists(path):
            return
        for e in json.load(open(path))['units']:
            if e['creature_id'] not in creatures:
                continue
            label = ("Jabbithole's database (its users' copy): a place its users saw this unit challenge %d counts "
                     "(in its reward pane, or a Combat challenge's target) in world %d (Jabbithole creature %s)" % (
                         e['challenge_id'], e['world_id'], ', '.join(map(str, e['jabbithole_creatures']))))
            for pos in e['positions']:
                place(e['world_id'], e['creature_id'], tuple(pos), 0, 0, e.get('role', 'activate'), label, RESPAWN_MS,
                      repeat=True, provenance='reference')

    place_challenge_units()

    # A receiver that only receives, placed at a hand-in where another receiver of the same
    # quest stands (one a later rule placed as the quest's giver): two copies of one NPC side
    # by side, either of which takes the hand-in. Scout Furlo 10278 gives and receives 3297
    # and stands at its receiver location; 23103 only receives it and stood 3 m away.
    def receiver_only(e):
        return e['role'] == 'receiver' and not ids_of(creatures[e['creature_id']], 'questIdGiven')

    def redundant_receiver(e):
        if not receiver_only(e):
            return False
        alternatives = set(receivers.get(e['quest_id'], [])) - {e['creature_id']}
        return any(f['world_id'] == e['world_id'] and f['creature_id'] in alternatives and not receiver_only(f)
                   and math.dist(f['position'], e['position']) <= STACK_RADIUS for f in out)

    out = [e for e in out if not redundant_receiver(e)]

    def correct_places():
        """Stand the units of CORRECTED_PLACES where the table says, once every rule has placed its units.
        A correction gives its position as (x, y, z) in the unit's world, or as (world, (x, y, z)) to move it to another world."""
        for (world, cid, qid), (target, why) in sorted(CORRECTED_PLACES.items()):
            hits = [e for e in out if (e['world_id'], e['creature_id'], e['quest_id']) == (world, cid, qid)]
            if len(hits) != 1:
                sys.exit('CORRECTED_PLACES: creature %d of quest %d in world %d matches %d placed units, not 1'
                         % (cid, qid, world, len(hits)))
            e = hits[0]
            to_world, pos = target if len(target) == 2 else (world, target)
            e['world_id'] = to_world
            e['position'] = [round(v, 4) for v in pos]
            e['basis'] = '%s; corrected by hand: %s' % (e['basis'], why)
            # The spot is a client row (a marker or a direction entry), not a guess.
            e['provenance'] = 'derived'

    correct_places()

    # An objective's unit that designed_scenery.json already places for the same quest and world is not placed again by a
    # guess (the Leg Bone display 53703 of 9129 stands in the museum from designed_scenery.json; the rule's copy stood 1.3 km
    # away beside its giver). Receivers are left alone: a hand-in may have a copy at each of its locations.
    with open(DATA + 'designed_scenery.json') as f:
        scenery = {(s['world_id'], s['creature_id'], s.get('quest_id')) for s in json.load(f)['spawns'] if s['role'] == 'activate'}
    # The watch script spawns its own actor. A permanent activation stand-in made bystanders see a
    # parked Crimson Siege Tank alongside the moving one (4762, This Little Land of Mines).
    scenery.update((r['world_id'], r['creature_id'], r['quest_id']) for r in escort_routes
                   if r['kind'] == 'watch' and (r.get('spline_ids') or r.get('points')))
    out = [e for e in out if not (e['role'] == 'activate' and (e['world_id'], e['creature_id'], e['quest_id']) in scenery)]

    # The relic displays (#1544). A "Relic Quest End" unit (Creature2, "... - Relic Quest End Qnnnn - ...") is the object a
    # relic stands as in the museum once its quest is handed in. It is shown by its own quest gate
    # (prerequisiteIdVisibility, a quest state, applied by the server to designed spawns: Zone.VisibilityGates.gate/1), but
    # no capture or table places it: 16 of them, none spawned. The rule stands each on its quest's pedestal (the activate
    # unit of the quest's "Relic Quest Obj" objective), where the pedestal stands, the displayed unit in place of it.
    # Whether retail's display stands in place is unconfirmed (its completion marker is the hand-in NPC's spot).
    # Behind the switch museum_displays. The pedestal has no gate of its own, so it is not hidden after the turn-in.
    def relic_quest(desc, tag):
        m = re.search(r' Q(\d{4})\b', desc or '')
        return int(m.group(1)) if m and tag in (desc or '') else None

    def quest_only_gate(pid, depth=3):
        p = prerequisites.get(pid or 0)
        if not p or depth < 0:
            return False
        for i in range(3):
            t, o = p.get('prerequisiteTypeId%d' % i, 0), p.get('objectId%d' % i, 0)
            if t == 0:
                continue
            if t == 11:
                if not quest_only_gate(o, depth - 1):
                    return False
            elif t not in (6, 68, 43, 22, 23, 33, 34, 35, 36):
                return False
        return True

    def gate_names(pid, qid, depth=3):
        # The gate names quest `qid` as a quest state (6), an objective state (43) or an objective (68, objectId the quest).
        p = prerequisites.get(pid or 0)
        if not p or depth < 0:
            return False
        for i in range(3):
            t, o = p.get('prerequisiteTypeId%d' % i, 0), p.get('objectId%d' % i, 0)
            if t in (6, 43, 68) and o == qid:
                return True
            if t == 11 and gate_names(o, qid, depth - 1):
                return True
        return False

    scenery_spawns = json.load(open(DATA + 'designed_scenery.json'))['spawns']
    captured_spawns = [(z['world_id'], s['position'], s.get('area_id', 0), s['creature_id'])
                       for z in json.load(open(DATA + 'creature_spawns.json'))['zone_spawns']
                       for kind in ('creature_spawns', 'object_spawns', 'resource_spawns') for s in z.get(kind, [])]
    for cid in sorted(creatures):
        c = creatures[cid]
        desc = c.get('description') or ''
        if 'Relic Quest End' not in desc:
            continue
        qid = relic_quest(desc, 'Relic Quest End')
        q = quests.get(qid) if qid else None
        pedestals = [o['data'] for o in (quest_objectives(q) if q else [])
                     if o.get('type') in ACTIVATE + ACTIVATE_GROUP and o.get('data') in creatures
                     and relic_quest(creatures[o['data']].get('description'), 'Relic Quest Obj') == qid]
        gate = c.get('prerequisiteIdVisibility') or 0
        if q is None or len(pedestals) != 1 or not gate_names(gate, qid) or not quest_only_gate(gate):
            unplaced.append({'creature_id': cid, 'role': 'display', 'quest_id': qid or 0,
                             'reason': 'relic display: no quest-gated pedestal for it (%d pedestal objectives, gate %s)'
                                       % (len(pedestals), gate)})
            continue
        pid = pedestals[0]
        # The pedestal's position: a placed unit of this rule set, a designed scenery unit, or the capture.
        cands = [(e['world_id'], e['position'], e['area_id'], 'designed')
                 for e in out if e['creature_id'] == pid and e['quest_id'] == qid]
        cands += [(s['world_id'], s['position'], s.get('area_id', 0), 'designed_scenery.json')
                  for s in scenery_spawns if s['creature_id'] == pid and s.get('quest_id') == qid and s.get('role') == 'activate']
        cands += [(w, p, a, 'captured') for w, p, a, cid2 in captured_spawns if cid2 == pid]
        spots = []
        for w, p, a, src in cands:
            if not any(w == w2 and math.dist(p, p2) < 1.0 for w2, p2, _, _ in spots):
                spots.append((w, p, a, src))
        if len(spots) != 1:
            unplaced.append({'creature_id': cid, 'role': 'display', 'quest_id': qid,
                             'reason': 'relic display: pedestal %d of quest %d has %d positions, not 1' % (pid, qid, len(spots))})
            continue
        world, pos, zone, src = spots[0]
        if any(e['world_id'] == world and e['creature_id'] == cid and e['quest_id'] == qid for e in out):
            continue
        out.append({
            'world_id': world, 'creature_id': cid, 'entity_type': entity_type(c), 'position': [round(v, 3) for v in pos],
            'rotation': [0.0, 0.0, 0.0], 'area_id': zone, 'display_info': display_info(cid),
            'faction1': c.get('factionId', 0), 'faction2': c.get('factionId', 0),
            'level': c.get('maxLevel') or c.get('minLevel') or 1, 'respawn_time_ms': RESPAWN_MS, 'quest_id': qid,
            'role': 'display', 'switch': 'museum_displays',
            'basis': ("relic display of quest %d, shown once it is handed in (prerequisiteIdVisibility %d): stands in place on "
                      "its pedestal %d (objective of %d, %s position); whether retail's display stands there is unconfirmed, "
                      "no capture or table places it: guess" % (qid, gate, pid, qid, src)),
            'provenance': 'guess',
        })

    # A creature that is its quest's giver and receiver is listed unplaced as a receiver (no receiver
    # location) before the giver rule places it at the objective marker: it stands, so it is not unplaced.
    stands = {(e['creature_id'], e['quest_id']) for e in out}
    unplaced = [u for u in unplaced if u['role'] != 'receiver' or (u['creature_id'], u['quest_id']) not in stands]

    for e in out:
        if e['quest_id'] in SWITCHED_QUESTS:
            e['switch'] = SWITCHED_QUESTS[e['quest_id']]
    out.sort(key=lambda e: (e['world_id'], e['quest_id'], e['creature_id'], e['position']))
    unplaced.sort(key=lambda e: (e['creature_id'], e['role'], e['quest_id']))
    doc = {
        '_comment': ("Designed spawns for quest creatures the NexusForever world data lacks (#102): "
                     "generated by tools/designed_spawns/generate.py, checked in so the placements can be reviewed and edited. "
                     "Every entry is a designed value (docs/design/designed-values.md, 'Designed spawns'): "
                     "its `basis` says what the position comes from."),
        'worlds': sorted(set(WORLDS) | set(s['world_id'] for s in out)), 'max_level': MAX_LEVEL, 'spawns': out,
        'unplaced': unplaced,
    }
    text = json.dumps(doc, indent=1)
    if args.check:
        current = open(args.out).read() if os.path.exists(args.out) else None
        if current != text:
            print('%s is stale: run python3 -I tools/designed_spawns/generate.py' % args.out)
            sys.exit(1)
        print('%s is up to date' % args.out)
        return
    with open(args.out, 'w') as f:
        f.write(text)
    by_quest = collections.Counter(e['quest_id'] for e in out)
    print('%d spawns for %d quests -> %s' % (len(out), len(by_quest), args.out))
    print('%d creatures unplaced' % len(unplaced))
    print(collections.Counter(e['role'] for e in out), collections.Counter(e['basis'].split(':')[-1].strip()[:20] if 'guess' in e['basis'] else 'marker/location' for e in out))


if __name__ == '__main__':
    main()
