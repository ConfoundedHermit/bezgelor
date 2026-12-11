# Explorer scavenger hunts, doors and activate checklists: what the data cannot play (design note, server gaps)

Status: **not changed**. The day-one bot plays Explorer vistas, areas, doors, scavenger hunts and cartography
(`DayOne.ExplorerPlan`, `DayOne.SettlerPlan`) and reports the missions the server cannot credit as
`path_mission_unsupported` with "server gap" in the detail. This note records what is missing. Evidence: the first
path-interleave run of the Exile Medic Explorer lane, levels 15 to 22 (episodes 49 and 120), where 7 hunts and 5
doors came back unsupported and one activate checklist (3205) stuck; counts below are over the whole path data,
each mission in the world of its episode, from `ExplorerPlan` (tests in `explorer_plan_test.exs`). A hunt is counted
under the first gap the plan meets (start creature, then clues in order), so its other gaps are not in the counts.

## Scavenger hunts (13): 12 of 56 can be played

The server starts a hunt on activating its start creature and solves a clue on a kill (CreatureDrop, type 0), an
activation (ActivateCreature, type 1) or a search within the clue's radius (Dig, type 2) (`Zone.PathHooks.hunt_unit/7`,
`search/4`). Until 2026-12-11 the server read types 0 and 1 the other way round, from the order of the Lua enum's names:
type 0 clues name creatures that carry the piece ("last seen in the possession of a Deadstar Marauder"; none of their
91 creatures has an activate spell) and type 1 clues objects to open (48 of their 49 creatures have one). The counts
below were made with that reading and need to be made again; the "kill clues that name objects" below are the
activate clues.
Activate and dig clues work over the wire (816, 843). The rest:

* **Kill clues that name objects (20 hunts).** The creatures of a CreatureDrop clue are nearly all crates, lockboxes, mounds
  and debris ("Eldan Lockbox", "Ammo Crate", "Disturbed Snow Mound"): of 51 creatures named by kill clues, 31 spawn only as
  entity type 10 (Simple objects), 17 have no spawn in their episode's world, and 3 are units or type 32. An attack on one is
  refused (cast result 0x33, no damage; seen over the wire on 23135 and 21211), so the server's kill credit never fires. What
  would decide it: whether the client credits a CreatureDrop clue on opening the object (activation), which the server
  credits for an ActivateCreature clue only. That is a guess; the client data does not say.
* **Kill clues that name nothing (11 hunts).** 787, 815, 831, 880, 796 and others: creature 0 and target group 0, only a
  minimap place and a radius. The server solves a clue by a creature, so these cannot be finished.
* **Start creature without a spawn (11 hunts)**, and **clue creatures without a spawn (2)**: for example 831, whose start creature
  21917 has no spawn in world 51.

## Doors (12): 19 of 36 can be played

Activating or killing one of a door's creatures (target groups, surface entrances) completes it
(`Path.Explorer.door_targets/1`; over the wire 788, 794, 793).

* **8 doors name no creature**: no activate or kill group, and entrance rows whose surface creature is 0 (entrance types 1 and 3
  by place only), e.g. 704 (door 4) and 1339 (door 36). The server credits a door only by a creature, so there is nothing
  to use. The interior of an entrance (`creature2IdMicro`, `worldZoneIdInsideMicro`) is not modelled either.
* **9 doors name creatures with no spawn** in the episode's world.

## Activate checklists (17): units counted once

Mission 3205 wants six units of creature 53771; the world has four spawns. A checklist counts a unit once, and again after its
respawn period (a designed 300 s when the spawn has none), so it needs a wait longer than the 300 s path slice. The bot reports
the stuck mission with that reason (`ExplorerPlan.checklist_hint/2`); it does not wait for a respawn inside a slice.
