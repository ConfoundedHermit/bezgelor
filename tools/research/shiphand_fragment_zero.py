#!/usr/bin/env python3
"""They Came from Fragment Zero! (shiphand, world 3180, public event 680): Level 1 and Level 2 data.

    python3 -I tools/research/shiphand_fragment_zero.py

Writes apps/bezgelor_data/priv/data/instances/fragment-zero.json and the event's entry in public_event_expeditions.json
(docs/research/2026-10-13-shiphands.md). What the tables give: the 38 objectives of event 680 with texts, flags, counts, target groups and
WorldLocation2 anchors, the creatures (descriptions say `[SH6-CBC] Shiphand Six`, the three wings `Xenobyte`/`Gronyx`/`Pell`), 86 anchors of
the map. What the archived Jabbithole pages give: who is involved, their levels, health and the bosses' ability lists. What nobody has:
where each creature stood and the order of the three wings; both are ours and labelled.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from shiphand_common import *  # noqa: F401,F403
from shiphand_common import Build, definition, wl, wl_yaw, facing, ring, off, lerp, ids, ab, ph, hazard, N, V, row, T, cname, VET_OVERRIDE, open_world_portals
import shiphand_kits as K  # noqa: E402

SOURCES = [
    'http://web.archive.org/web/20150317182016/http://www.jabbithole.com/public-events/they-came-from-fragment-zero-680 (event page: objectives and NPCs)',
    'https://web.archive.org/web/20250815110929/https://wildstaronline-archive.fandom.com/wiki/Shiphand_Missions (shiphands: 1 to 5 players, 15 to 45 minutes, scale with the group, repeatable)',
    'https://web.archive.org/web/20220817065823/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/2015-05-05 and https://web.archive.org/web/20220120142917/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/Reloaded (patch notes)',
]

# veteran twins the descriptions do not pair
VET_OVERRIDE.update({67526: 69672, 67527: 69673, 67528: 69674, 67516: 69629, 67518: 69630, 67519: 69631, 67520: 69632, 67999: 69681, 68000: 69682,
                     68883: 69687, 67551: 69667, 67553: 69668, 68860: 69695, 68811: 0, 68812: 0})

EV = 680
b = Build('fragment-zero', 'They Came from Fragment Zero!', 3180, 'Map/ShiphandLevel6', EV,
          zones=sorted({r['worldZoneId'] for r in T['WorldLocation2'] if r['worldId'] == 3180 and r['worldZoneId']}),
          matching_maps=[72, 79, 115], level_n=6, level_v=50, entry_level=6,
          level_basis='derived: MatchingGameType 58 "Expeditions - 6+" (minimum level 6); the creatures are level 6 on the archived Jabbithole pages (Prototype Alpha, Life-Overseer, '
                      'Project "Matron": level 6) and the veteran rows level 50 (Creature2 tier 2)',
          entrance_wl=48725, entrance_basis='NF world DB Instance/Expedition/Fragment Zero.sql: map_entrance (mapId 3180, team 0, WorldLocation2 48725), on the surface beside the ship (the end objective 4642 is at 48683, 2.5 m away)',
          doc_basis='the 38 PublicEventObjective rows of event 680, WorldLocation2 of world 3180, Creature2, TargetGroup and the archived Jabbithole pages')
b.sources = SOURCES
b.entrances_extra.append({
    'kind': 'exit_portal', 'label': 'Transport from Fragment Zero (the ship)', 'world_id': 3180, 'creature_id': 69013, 'instance_portal_id': 185,
    'position': [9859.7, -766.0, -5832.5], 'yaw': -90.0, 'provenance': 'guess',
    'basis': ('derived: Creature2 69013 "Transport from Fragment Zero" (entity type 14, activate spell 78154 with an effect of type 17, InstancePortal 185 of type 3 = exit, levels 6 to 50) is the client\'s own way out of this world; '
              'no spawn of it survives (the NexusForever world database has none), so where it stands is a guess: on the surface 4 m from Captain Hugo\'s place at the ship (WorldLocation2 48683), '
              'at the spot where report 2162 stood, which is walkable ground')})
b.portals = open_world_portals({68961, 69012, 69029, 69030}, 'the doors "Transport to Fragment Zero" of the capitals\' quests')

# -- places (anchors of the client; unreferenced ones are named by what is around them) -----------------------------------
SURFACE_PACKS = [49414, 48526, 48681, 49526, 49395, 48529]        # unreferenced anchors of zones 4619/4620 away from the start
CRATES = [48719, 49393, 49341, 49298, 48528, 49381, 48526, 48681, 49526, 49395]  # ten Cargo Crates (50722 is Lola's)
AMBUSH = [49404, 49405, 49413, 49298, 49393, 48719]
INCUBATION = [49339, 48722, 49300, 48720, 48721, 49352, 49353, 48714]
BIOMATICS = [49340, 49351, 49230, 49301, 49348, 49231, 49232, 49345, 49350, 49355, 49354, 49349, 49356, 49419, 49233]
CRECHE = [48672, 49342, 49302, 48664, 48530, 48531, 49458, 49459, 49465, 49467, 49468]

B_ = 'Objective %s "%s" (derived)'
SKEECH = [67516, 67518, 67519, 67520]


def pack(phase, anchor_id, kinds, radius, basis, prov='guess'):
    center = wl(anchor_id)
    pts = ring(center, radius, len(kinds))
    for cid, p in zip(kinds, pts):
        b.add(phase, cid, p, facing(p, center), basis=basis % anchor_id, prov=prov)


# Phase 0: the surface (from the start).
for i, a in enumerate(SURFACE_PACKS):
    kinds = [SKEECH[(i + k) % 4] for k in range(4)][:3 + (i % 2)]
    pack(0, a, kinds, 4.0, 'Objective 4416 "Eliminate the hordes of Skeech infesting the area" (20 to 200, TargetGroup 12254 = Creature2 67516 / 67518 / 67519 / 67520) on the surface, anchor WorldLocation2 48728 (r400) (derived); '
         'a pack of Space Skeech at the unreferenced anchor %d (a client row near no objective) is a guess about what the row is for')
for a in CRATES:
    b.add(0, 67965, wl(a), 0.0, basis='Objective 4431 "Collect Cargo Crates located on the surface of Fragment Zero" (10, virtual item 1176, TargetGroup creature 67965) at WorldLocation2 48727 (r400) (derived); a crate on the unreferenced anchor %d is a guess' % a)
# the two lost recordings (objectives 4454 / 4455; creature 67967 "A Private Sanctum", 67968 "To-Do List"): Ohmna's in the Xenobyte wing, Lucent's in the Gronyx wing
b.add(0, 67967, wl(48714), 0.0, basis='Objective 4454 "Find Ohmna\'s hidden recording" (TargetGroup 12276 = Creature2 67967 "JRNL - ohmna\'s recording - fragment zero") (derived); in the Incubation Complex on an unreferenced anchor (48714): a guess')
b.add(0, 67968, wl(49233), 0.0, basis='Objective 4455 "Find Lucent\'s hidden recording" (TargetGroup 12279 = Creature2 67968 "JRNL - lucent\'s recording - fragment zero") (derived); in the Biomatics Chamber on an unreferenced anchor (49233): a guess')
# Freight Supervisor Lola, instance version: the giver of 10126 and the receiver of it and of the four "Lost in the Ring" quests,
# at their Quest2 receiver location.
b.add(0, 71762, wl(50722), facing(wl(50722), wl(48725)), name='Freight Supervisor Lola', prov='derived',
      basis='Creature2 71762 "Freight Supervisor Lola - Instance Version - Q10126" gives 10126 "Expedition: They Came from Fragment Zero!" '
            'and receives it and the four "Lost in the Ring" quests 9837, 9838, 9873, 9874 (derived); Quest2.WorldLocation2IdReceiver '
            'of all five is 50722, here beside the arrival (derived); facing the arrival (48725) is a guess')
# The airlocks' iris doors: each wing's layout (placed by the map as a PROp record) has two PRP_Door_IrisEldanMicro_000 props. The
# positions and yaws are the layout's props through the placement's rotation (the area and layout files, read as
# tools/research/npe/prop_bindings.py reads them). (wing, placement prop id, layout, [(layout prop id, position, yaw)]).
IRIS_DOORS = [
    ('Incubation Complex', 6247409, 'STR_NaturalCave_003 (dressing 6)', [
        (3742, [9696.38, -769.33, -6097.0], 84.3), (3799, [9665.15, -769.33, -6100.08], -95.7)]),
    ('Life-Overseer\'s Creche', 6247412, 'STR_NaturalCave_008 (dressing 7)', [
        (10773, [9827.51, -782.47, -6331.56], -167.4), (10797, [9834.37, -782.47, -6300.95], 12.6)]),
    ('Biomatics Chamber', 6247386, 'STR_NaturalCave_006 (dressing 11)', [
        (12269, [10102.53, -773.93, -6117.73], -90.0), (12293, [10132.88, -781.86, -6117.77], 90.0)]),
]
for wing, placement, layout, props in IRIS_DOORS:
    for uid, pos, yaw in props:
        s = b.add(0, 65769, pos, yaw, name='Iris Door', prov='derived', entity_type=4, display=24060, faction=219,
                  basis=('The airlock of the %s: the map places the layout %s as prop %d, and its prop %d is a '
                         'PRP_Door_IrisEldanMicro_000 (derived: the area and layout files). A unit on a layout prop has ActivePropId '
                         '(prop << 32) | placement, and Creature2 65769 "Iris Door - Explorer - Global - Eldan Door" (entity type 4, '
                         'display 24060) is the unit retail bound to such props: the capture binds six of them so in world 1061 '
                         '(derived). The client keeps the prop shut until a door unit says open; that these stand open from the '
                         'start is designed (no door locks a group in, as Scripts.Expedition opens its phase doors)') % (wing, layout, placement, uid))
        s['active_prop_id'] = (uid << 32) | placement
        s['open'] = True

# Phase 1: the friendly Skeech that leads the way (objective 4422).
b.add(1, 67991, wl(48709), facing(wl(48709), wl(49225)), basis='Objective 4422 "Follow the friendly Skeech and find out if it knows anything about the missing crew" (trigger volume at WorldLocation2 49225) (derived); '
      'Creature2 67991 "E-754 Escort" ("Space Skeech Friendly Escort", faction 219 neutral) (derived); it waits at the first objective\'s anchor 48709 (guess)')

# Phase 2: the Skeech ambush (objective 4425), eight of them around the ambush anchor.
amb = wl(49225)
for k, a in enumerate(AMBUSH + [49298, 49393]):
    p = wl(a) if k < 6 else ring(amb, 9.0, 2, 90.0)[k - 6]
    b.add(2, 67999 if k % 2 == 0 else 68000, p, facing(p, amb), basis='Objective 4425 "Survive the Skeech ambush" (Exterminate, at WorldLocation2 49225) (derived); Creature2 67999 "R-163 Ambusher" / 68000 "T-271 Trapper" '
          '("Opening Ambush": derived); the six unreferenced anchors 49404 49405 49413 49298 49393 48719 stand within 15 m of the ambush anchor (derived), eight ambushers on them is a guess')

# Phase 3: the Incubation Complex (the Xenobyte wing).
b.add(3, 67966, wl(48716), 0.0, basis='Objective 4424 "Search Crewmate Jo\'s corpse" (TargetGroup 12274 = Creature2 67966) at WorldLocation2 48716 (derived)')
for k in range(10):
    a = INCUBATION[k % len(INCUBATION)] if k < len(INCUBATION) else INCUBATION[k - len(INCUBATION)]
    pts = ring(wl(a), 2.5, 3, 40.0 * k)
    for j, p in enumerate(pts):
        b.add(3, 68811 if (k + j) % 2 == 0 else 68812, p, 0.0, basis='Objective 4632 "Smash Xenobite Eggs inside the Incubation Complex" (30, WorldLocation2 48521) (derived); Creature2 68811 Xenobite Egg Small / 68812 Large (faction 248, "Quest Object"); '
              'three eggs on each of ten anchors of the corridor (the unreferenced anchors between the airlock and the Prototypes) is a guess')
for k, a in enumerate(INCUBATION[2:7]):
    pack(3, a, [67551, 67553, 67551][:2 + k % 2], 3.5, 'Xenobyte wing trash: Creature2 67551 "W-672 Crawler" / 67553 "C-249 Creeper" ("Deep Space Crawler / Creeper", faction 248, derived) in the Incubation Complex; a pair on the unreferenced anchor %d is a guess')
protos = [('alpha', 67526, 49360, 4423, 'Alpha'), ('beta', 67527, 48715, 4449, 'Beta'), ('delta', 67528, 49359, 4450, 'Delta')]
for key, cid, a, obj, nm in protos:
    b.add(3, cid, wl(a), facing(wl(a), wl(48711)), basis='Objective %d "Defeat Prototype %s inside the Incubation Complex" at WorldLocation2 %d (derived); TargetGroup %d = Creature2 %d / %d (derived)' % (obj, nm, a, {4423: 12269, 4449: 12270, 4450: 12271}[obj], cid, ids(cid)['veteran']),
          prov='derived', role='boss', encounter=key)

# Phase 4: the Biomatics Chamber (the Gronyx wing).
b.add(4, 67931, wl(48726), 0.0, basis='Objective 4432 "Search Crewmate Syrus\' corpse" (TargetGroup 12264 = Creature2 67931) at WorldLocation2 48726 (derived)', prov='derived')
pan = ring(wl(48726), 5.0, 3, 20.0)
for k, p in enumerate(pan):
    b.add(4, 68856, p, facing(p, wl(48726)), basis='Objective 4635 "Deactivate all of the Facility Defense Control Panels inside the Biomatics Chamber" (3, TargetGroup 12461 = Creature2 68856) at WorldLocation2 48726 (derived); three panels in a ring round the anchor is a guess')
matron = b.add(4, 69088, wl(48723), facing(wl(48723), wl(48732)), basis='Objective 4417 "Defeat Project "Matron" inside the Biomatics Chamber" at WorldLocation2 48723 (derived); TargetGroup 12255 = Creature2 69088 / 69664 (derived)', prov='derived', role='boss', encounter='matron')
for k, a in enumerate(BIOMATICS[:11]):
    kinds = [SKEECH[(k + j) % 4] for j in range(3)] + ([68883] if k % 3 == 0 else [])
    pack(4, a, kinds, 3.5, 'Gronyx wing trash: Space Skeech (Creature2 67516 / 67518 / 67519 / 67520 and the "Exploder" K-486 Striker 68883, faction 248, derived) in the Biomatics Chamber; a pack on the unreferenced anchor %d is a guess')

# Spawn Matron only once her kill can count. Move her after assigning the room's spawn IDs so they stay stable.
MATRON_PHASE = 8
matron['phase'] = MATRON_PHASE
b.counts[4] -= 1
b.counts[MATRON_PHASE] = 1

# Phase 5: the Life-Overseer's Creche (the Pell wing).
b.add(5, 67522, wl(48663), facing(wl(48663), wl(48682)), basis='Objective 4444 "Defeat the Life-Overseer inside the Life-Overseer\'s Creche" at WorldLocation2 48663 (r5) (derived); TargetGroup 12266 = Creature2 67522 / 69635 (derived)', prov='derived', role='boss', encounter='life_overseer')
b.add(5, 67961, wl(48674), 0.0, basis='Objective 4445 "Locate Captain Hugo inside the Life-Overseer\'s Creche" (TargetGroup 12267 = Creature2 67961) at WorldLocation2 48674 (derived)', prov='derived')
for k, a in enumerate(CRECHE[:8]):
    kinds = [67894, 67895, 67894][:2 + k % 2] if k % 3 != 2 else [68822, 68822]
    pack(5, a, kinds, 3.0, 'Pell wing trash: Creature2 67894 "Overseer\'s Probe" / 67895 "Overseer\'s Detector" ("Pell Probe / Detector", faction 218) and 68822 "Floatibolli" in the Creche (derived); a pack on the unreferenced anchor %d is a guess')

# Phase 6: Hugo, who has a way out (objective 4641); phase 7: the way back (objectives 4447, 4642).
b.add(6, 68886, wl(49299), facing(wl(49299), wl(48683)), basis='Objective 4641 "See if Captain Hugo has a way out of this mess!" (talk, TargetGroup 12471 = Creature2 68886) at WorldLocation2 49299 (derived)', prov='derived')
ship = wl(48683)
b.add(7, 68854, ship, facing(ship, wl(49299)), basis='Objective 4642 "Speak with Captain Hugo before leaving Fragment Zero" (talk, TargetGroup 12458 = Creature2 68854, completes the event) at WorldLocation2 48683 (derived)', prov='derived')

# -- the event --------------------------------------------------------------------------------------------------------------
SEQ = [[4397], [4422], [4425], [4426], [4421], [4423, 4449, 4450, 4424], [4427], [4429], [4420], [4417, 4432], [4418], [4430], [4443], [4444], [4445], [4446], [4641], [4447], [4642]]
CREDIT = {
    4425: {'kill': [67999, 68000, 69681, 69682, 69696, 69697], 'amount': 1},
    4632: {'kill': [68811, 68812, 69132, 69133]},
    4431: {'activate': [67965]},
    4448: {'activate': [67967, 67968]},
    4454: {'activate': [67967]}, 4455: {'activate': [67968]},
    4445: {'activate': [67961]},
    4641: {'interact': [68886]},
    4642: {'interact': [68854]},
}
PHASE_ON = [{'phase': 1, 'on': 'active:4422'}, {'phase': 2, 'on': 'active:4425'}, {'phase': 3, 'on': 'active:4426'}, {'phase': 4, 'on': 'active:4429'},
            {'phase': 5, 'on': 'active:4430'}, {'phase': 6, 'on': 'active:4641'}, {'phase': 7, 'on': 'active:4447'},
            {'phase': MATRON_PHASE, 'on': 'active:4417'}]
b.definition = definition(
    EV, 'They Came from Fragment Zero! (shiphand, world 3180)',
    'designed. The 38 objectives with their texts, flags, counts, target groups and WorldLocation2 areas are the client tables (derived); the order of the steps follows the quest direction ids, the zone ids '
    '(Incubation Complex 4625, Biomatics Chamber 4627-4631, Creche 4633-4635) and the objective texts ("continue the search", then "search for Captain Hugo": the last wing is the Creche) (guess); the order of '
    'the two optional wings is ours. The creature that completes each activation, talk or kill objective is read from the target groups (derived) or named in credit (guess). The gold medal needs every optional objective '
    'and the 30 minute timer 4690 (the veteran-only objectives 4584-4586, 4684, 4686 and 4693 are not built: the notes of the instance document)',
    SEQ, CREDIT, PHASE_ON,
    bonus=[4416, 4431, 4448, 4632, 4635, 4690], hold=[],
    enter=[4397, 4421, 4420, 4443, 4447],
    counts={4397: 1, 4421: 1, 4420: 1, 4443: 1, 4445: 1, 4641: 1, 4642: 1, 4425: 8, 4447: 1},
    extra={'locations': {'4447': 48683},
           # 4421 "Search inside the Incubation Complex for $(creature=67966)" (Script): its WorldLocation2 48521 is a 1 m marker
           # in WorldZone 4625 "Incubation Complex", outside the airlock's outer door, which the group passes before 4426 (done at
           # 48711 inside the airlock, 28 m further in) opens it (derived). Being inside the zone does it as well (designed reading,
           # reports 1361, 1430, 1609, 1720; switch config :bezgelor_world, event_enter_zones: false).
           'enter_zones': {'4421': 4625},
           # The prototypes (4423, 4449, 4450) stand from the airlock on and open after 4421; one killed before then used to count
           # for nothing and never came back (reports 1720, 1859). Keep early credit for Project "Matron" (4417) as a fallback,
           # although her regular spawn now waits for the kill objective (report 2273). Designed; switch config
           # :bezgelor_world, event_early_kills: false.
           'early_kills': [4423, 4449, 4450, 4417]})

# -- the encounters ---------------------------------------------------------------------------------------------------------
b.encounters = [
    K.boss('alpha', 'Prototype Alpha', 4423, ids(67526), 'prototype-alpha-278', 'prototype-alpha-278-veteran', level=6,
           notes='One of the three Xenobyte prototypes of the Incubation Complex; any order (objectives 4423, 4449, 4450 are active together).'),
    K.boss('beta', 'Prototype Beta', 4449, ids(67527), 'prototype-beta-278', 'prototype-beta-278-veteran', level=6,
           notes='One of the three Xenobyte prototypes; the same ability list as Alpha and Delta (the archived pages list the same five spells).'),
    K.boss('delta', 'Prototype Delta', 4450, ids(67528), 'prototype-delta-278', 'prototype-delta-278-veteran', level=6,
           notes='One of the three Xenobyte prototypes; the same ability list as Alpha and Beta.'),
    K.boss('matron', 'Project "Matron"', 4417, ids(69088), 'project-matron-280', 'project-matron-280-veteran', level=6,
           notes='The Biomatics Chamber boss (Skeech Queen 2H Staff kit): Arcane Bolt is her auto-attack; the rest are her rotation.'),
    K.boss('life_overseer', 'Life-Overseer', 4444, ids(67522), 'life-overseer-279', 'life-overseer-279-veteran', level=6,
           notes='The Creche boss, a Pell scientist\'s remote body (Humanoid 2H Staff kit).'),
]
# -- Level 2: what else the mission does ---------------------------------------------------------------------------------------------
HORDE_KINDS = [ids(c) for c in SKEECH]
PATH = [49299, 48719, 49225, 49414, 50722, 48683]
b.extra['shiphand'] = {
    'join_auras': [77905, 78215],
    'phase_auras': {'2': [76786]},
    'exit': {
        'creature': 69013, 'at': [9859.7, -766.0, -5832.5], 'yaw': -90.0, 'switch': 'fragment_zero_exit', 'provenance': 'guess',
        'basis': ('The client\'s exit object of this world, Creature2 69013 on InstancePortal 185 (type 3, an exit), stands once the mission\'s event has ended, in success or failure (see the exit_portal entrance for the place). '
                  'That it appears at the end and not from the start is a guess (the report: no exit appears when the expedition is complete); /c leave works at any time. '
                  'Switch: config :bezgelor_world, :fragment_zero_exit (FRAGMENT_ZERO_EXIT)')},
    'death_spawns': [{
        'creatures': [68811, 68812, 69132, 69133], 'spawn': {'normal': 69134, 'veteran': 69671}, 'aggro': True,
        'provenance': 'guess',
        'basis': ('Creature2 69132 / 69133 are "Xenobite Egg ... - Fragment Zero - Spawns Xenobite" and 69134 "W-671 Hatchling" is described "Deep Space Crawler - Xenobite Egg Smash" (veteran 69671) (derived): a smashed egg lets a hatchling out; '
                  'that it comes out of the egg that was smashed, and attacks, is a guess')}],
    'waves': [{
        'id': 'hordes', 'creatures': HORDE_KINDS, 'sites': SURFACE_PACKS, 'pack': 3, 'cap': 12, 'radius': 4.0, 'every_ms': 25000, 'aggro': False,
        'start': 'load', 'stop': {'event': EV, 'objective': 4416, 'status': 'succeeded'},
        'provenance': 'guess',
        'basis': ('Objective 4416 "Eliminate the hordes of Skeech infesting the area" asks for 20 (and 4584-4586 for 50, 100 and 200, 4686 for 250 experimental Skeech: derived): the surface keeps refilling while the hordes are the group\'s optional goal; '
                  'a pack of three on one of the six surface sites every 25 s while fewer than twelve stand, until the objective is done, is a guess')}],
    'escort': {
        'creature': ids(68860), 'faction': 466, 'path': PATH, 'near': 45.0, 'arrive': 6.0, 'tick_ms': 2000, 'speed': 7.0,
        'wait_for_waves': True, 'wave_wait_max_ms': 90000,
        'start': {'event': EV, 'objective': 4447, 'status': 'active'},
        'waves': {'1': [ids(69062), ids(69064)], '2': [ids(69063), ids(69065)], '3': [ids(69062), ids(69065)], '4': [ids(69064), ids(69063)]},
        'provenance': 'guess',
        'basis': ('Objective 4447 "Stay close to Captain Hugo in order to get back to the ship safely" (derived); Creature2 68860 "captain hugo - lvl 6 runner hugo" (faction 466, veteran 69695) and 69062-69065 "Fragment Zero - Escape Brawler / Fighter / Berserker / Shaman" '
                  '(derived): Hugo runs from the Creche\'s door (49299) over the surface\'s anchors (48719, 49225, 49414, 50722) to the ship (48683), waits when nobody is within 45 m, and the Escape Skeech meet him at each anchor; the path and the waves are guesses. Waiting: at each anchor where a wave spawns, Hugo holds until every creature of that wave is dead, at most 90 s (wave_wait_max_ms), then walks on; '
                  'the wait is designed (docs/design/designed-values.md, Shiphands), not from retail'),
    },
    'provenance': 'guess',
    'basis': ('Fragment Zero\'s low gravity ("Fragment Zero\'s gravity is significantly lower than that of Nexus": Spell4 77905 tooltip, derived) and Space Helmet (78215) are put on every player who joins; the Skeech ambush "You have stumbled into a trap!" '
              'roots the group for 6 s (Spell4 76786, derived) when the ambush phase begins; the rest of the block is described on each entry')}

b.trash = [
    K.trash('skeech_shaman', 'S-346 "Shaman"', ids(67520), 's-346-shaman-277', level=6),
    K.trash('skeech_fighter', 'F-628 "Fighter"', ids(67518), 'f-628-fighter-277', level=6),
    K.trash('skeech_berserker', 'Z-537 "Berserker"', ids(67519), 'z-537-berserker-277', level=6),
    K.trash('skeech_exploder', 'K-486 "Striker"', ids(68883), 'x-825-exploder-277', level=6),
    K.trash('skeech_trapper', 'T-271 "Trapper"', ids(68000), 't-271-trapper-277', level=6),
]

b.notes = [
    'Fragment Zero is a shiphand (the 2015 Reloaded patch renamed shiphands expeditions). The matching map ids are 72 (normal), 79 (veteran) and 115 (Prime); the instance is entered through the group finder, the Transport to Fragment Zero doors of Deradune, Algoroc, Ellevar and Celestion, or !instance enter 3180.',
    'The retail spawn list does not survive; creatures stand on the client\'s anchors (objective anchors and the unreferenced WorldLocation2 rows between them), grouped by wing as the creature descriptions name the wings (Xenobyte = Incubation Complex, Gronyx = Biomatics Chamber, Pell = Life-Overseer\'s Creche). The positions are guesses.',
    'Not built: the veteran-only objectives (Black Box 4693, 50/100/200 hordes 4584-4586, experimental Skeech 4686, 100 crates 4684), the Pell cinematics, the forcefield doors (the iris doors of the airlocks stand open), the security beams of the Gronyx wing, Life-Overseer\'s Boon and the speed, regeneration, absorption and critical buffs (Spell4 79001-79008).',
]

if __name__ == '__main__':
    b.write()
