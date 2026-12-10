defmodule BezgelorWorld.Spell.Prerequisite do
  @moduledoc """
  Prerequisite.tbl evaluation for the spell pipeline, ported from NexusForever
  `PrerequisiteManager.Meets`: each entry has up to three conditions (type,
  comparison, objectId, value), combined with AND (flags 0) or OR (flags 1).
  Conditions of type 0 are skipped; unhandled types and comparisons fail, as in
  NexusForever.

  Conditions are checked against a `BezgelorWorld.Spell.Unit` map. Handled types:

    * 4 Faction, for the harvesting factions only (the Faction2 children of 841 "Harvesting
      Nodes": 876 mining, 994 farming, 995 tree and 996 relic node): the unit's faction compared
      with `value`. Each gathering tool's damage rows name their node this way (29471-29474), so
      one row lands on a node, not both. The type's other rows (player and creature factions)
      stay unhandled.

    * 1 Level, 2 Race, 3 Class, 11 OtherPrerequisite, 6 QuestState
      (NexusForever's checks; race, class and the quest log (`:quests`) are on
      the units quest checks build).

    * 214 SpellBaseId - the unit knows the Spell4Base `objectId` (`:abilities`).
    * 221 - the Spell4Base `objectId` is on the unit's Limited Action Set
      (`:action_set`). NexusForever doesn't handle it ("Spell221 ... could be
      SpellBase"). The LAS reading comes from the Warrior auto-attack (Spell4 55543):
      its proxies cast Relentless Strikes if 221 holds for it, else Menacing Strike,
      else a plain strike. Every Warrior knows Relentless Strikes from level 1, so
      a "known" check (that's type 214) would make the other two unreachable.
    * 73 Vital - the unit's Vital `objectId` compared with `value` (Rampage:
      Kinetic Energy > 250). NexusForever has the check but disabled until it
      has vitals; this enables it (`BezgelorWorld.Spell.Vital`).
    * 15 UnderSpell - the unit is under (has an active) Spell4 `value`.
      NexusForever doesn't handle it. Units have no auras yet, so it's never
      Equal and always NotEqual: Relentless Strikes' Kinetic Energy grant is
      gated on "not under 42908".
    * 44 InTargetGroup - the unit is (Equal) or is not (NotEqual) in TargetGroup `value`: a
      creature whose Creature2 the group lists (TargetGroup types 1, and 10 and 11 through the
      groups they list; `BezgelorData.Paths.target_group_creatures/1`). The client's check
      (0x14049ee40) looks the group up by `value` and tests the unit with 0x3b4a20; Equal is the
      unit matching. A type 3 group lists factions (the gathering tools' cast targets, 1879
      "mining node or plant"): the unit's own faction is looked up. Tether Mine's trap (SummonTrap `dataBits05` 29445) is set off by no unit of
      the class pets' groups (9019-9024, 10493, 8414). Groups of other types (races, ...) hold
      no unit here.
    * 129 SpellObj - the unit has an active spell (aura) of Spell4Group
      `objectId` (Equal) or none (NotEqual), as the client's check walks the
      unit's spells. NexusForever names the type but has no check. Sprint's
      speed modifiers depend on it (group 539, the Sprinter item special).
    * 130 (NexusForever "Spell130") - the unit has an active spell of Spell4Group `objectId`
      cast by the other unit of the check (Equal) or none (NotEqual). The client (case 130 of
      the switch, 0x1404a2bd8) passes the other unit's id to 0x140469a70, which walks the unit's
      spells (+0x15c8) for one whose caster (+0x154) is that id and that the spell table (vtable
      +0x38) puts in the group; with no other unit, Equal fails and NotEqual holds; `value`
      isn't read. The area spells' preferred targets are the use: Mending Probes 41333's 43686
      is NotEqual group 743, the group of its own HoT 41334 (list 839), so the probes go first to
      allies without this Medic's probes (`Spell.AoeTargets`). The other unit is passed to
      `met?/3`; the unit's spells and their casters are `:aura_casters` (`{spell4_id,
      caster_guid}`).
    * 28 InCombat - the unit is in combat (Equal) or not (NotEqual), from its
      `:in_combat?` (the zone sets it for players: on a creature's threat
      list). NexusForever has the type but no handler. It gates resource
      builders: Flak Cannon's and Pulse Blast's Volatility (903), Mind Over
      Body's Psi Point (5060), so they build only in combat as in WildStar.
    * 227 EldanAugmentation227 ("Eldan augmentation requirement not met") - the AMP
      (EldanAugmentation id) `objectId` is among the unit's active AMPs (Equal) or is not
      (NotEqual); any other comparison is false. The client's function (case 0xe3 of
      FUN_1404a2100, vtable slot 0x198 -> 0x14049d760) takes the comparison and `objectId`
      (`value` is not read), requires the unit to be the local player and calls
      FUN_1403cdf50(player, objectId, active spec, 0), which scans the active action set's
      list of 16-bit AMP ids for it (and, while an unsaved edit is open, the edit's list):
      found is 1, not found 0; the comparison 1 returns that, 2 its negation, else 0. The
      unit's `:amp_ids` are the active set's committed AMP ids (`Spell.Unit`). The 18 uses
      gate the class abilities of level 16 (SpellLevel prerequisiteId). NexusForever names
      the type and has no check.
    * 59 SpellStack - the unit's stack count of the aura Spell4 `objectId`,
      compared with `value`. NexusForever names it Spell59 ("Spell
      requirements not met") with no check. The Medic's Power Charge is the
      evidence chain: Discharge's proxy spell 80382 casts "Power Charge"
      42569 while its stacks are under 2 (prerequisite 33154: 42569, <, 2)
      and casts 80383 - whose VitalModifier grants the Actuator and whose
      SpellForceRemove clears the charges - at exactly 2 (32921: 42569,
      Equal, 2). 592 of the 610 type-59 conditions name a Spell4Aura id.
      The count is `:aura_stacks` (`%{spell4_id => stacks}`, `Spell.Unit`);
      without it, a spell listed in `:auras` counts 1.
    * 19 TradeSkillProfession ("You must have the correct tradeskill tier") -
      `objectId` is a TradeskillTier row; the unit's tier in that row's
      tradeskill (`:tradeskills`, `%{tradeskill_id => tier}`, 0 without it) is
      compared with the row's tier, as the client does; `value` isn't read (the
      harvest nodes use ">= tier"). NexusForever names the type but has no check.
    * 179 - the unit's Creature2Difficulty id compared with `objectId`
      (NexusForever "Unknown179"). Prerequisites of this type test exactly the
      ids 1-12 of Creature2Difficulty, and they gate creature auto-attack damage
      (e.g. "[AUTO-ATTACK](ct) Yeti": 0.55 scaling below difficulty 6, 0.8
      above 7). Players have no difficulty, so it never holds for them.
    * 117 PublicEvent - the public event `objectId` is one the client knows (the
      player is in it: `:public_events`, a set of event ids); NotEqual: it isn't.
      The client's function (WildStar64.exe FUN_1404a0540) looks the event up and
      reads no value; any other comparison is false.
    * 118 PublicEventObjective - the status of the objective `objectId` equals
      (NotEqual: differs from) `value` (0 Inactive, 1 Active, 2 Succeeded,
      3 Failed: the client's PublicEventStatus constants). An objective the
      client doesn't know, or of an event that isn't active, reads as 0
      (FUN_1404a0590). `:public_event_objectives` maps objective id to status
      for the active events the player is in (`Zone.PublicEvents.unit_view/2`);
      a unit without the keys is in no event. The data: 2,392 of 2,422
      conditions name an objective in `objectId`; `value` is 1 in 1,689 rows and
      2 in 658.
    * 120 PublicEventTeam - the player is in the public event `objectId`, the
      event is active, and the team it joined (`:public_event_teams`, event id
      => PublicEventTeam id from its ServerPublicEventStart) is `value`; a
      `value` of 0 asks only for the active event. NotEqual negates; any other
      comparison is false. The client's function (FUN_1404a0760) compares
      `value` with the event object's vtable +0x170, the slot its Lua
      `PublicEvent:GetJoinedTeam` (0x140689f20) returns; the values in the data
      (1, 2, 3, 4, 5, 8, 9) are PublicEventTeam ids (1 Public Team, 4 Exiles,
      5 Dominion, 8 Attacker, 9 Defender). Gargantua's Lethargic (Spell4 82929)
      persists while 38825 holds: event 852 on team 1, in combat.
      119 and 200 are decoded in the registry but stay unhandled: what the
      client's objective objects return for them is not known.
    * 14 ItemOnCharacter ("Inventory requirement not met") - the item `value` is on the
      character (Equal) or is not (NotEqual); any other comparison is false. The
      client's function (WildStar64.exe 0x14049d200, vtable slot 0x128 of the
      manager) calls its inventory's `FUN_1403ac590(inventory, 0x303, item)`, which
      scans the item containers selected by the flags (0x303: the first two
      containers and containers 8 and 9) for the item id and answers a bool, and
      reads `objectId` nowhere (it is 0 in the rows, `value` the item: 81325, 40685,
      ...). NexusForever names it and has no check. The server reads the equipped items
      and the bags (`:items`, or the unit's `:character_id`, whose saved inventory is
      loaded when a condition of this type is evaluated); the bank is not counted.
    * 22, 23, 33, 34, 35, 36 QuestObjective0 to QuestObjective5 ("Quest objective
      requirements not met") - the progress of objective 0 to 5 of the quest `objectId`,
      compared with `value` by any comparison. The client's function (0x14049f4d0, slot
      0x408, the selector 0 to 5 passed by the switch cases 0x16, 0x17, 0x21-0x24) looks
      the quest up, takes the objective's goal if the quest is Completed (state 3,
      FUN_140551840) and its progress otherwise (FUN_1406113b0), 0 for a quest the
      player does not have, and runs the generic compare. The data agrees: type 23
      has 379 conditions, `value` 0 to 5, 291 of them Equal. Needs the quest log
      (`:quests`).
    * 26 InSubZone ("Incorrect zone") - the player is in WorldZone `value` or in a zone
      inside it (Equal), or is not (NotEqual); `objectId` is 0 in every row. The client's
      function (0x14049e680, slot 0x2a0) calls FUN_1403c92e0(value): true when the current
      zone id (client state +0x74ec) is `value`, else it walks the current WorldZone row's
      parent (field 2, `parentZoneId`) up until it meets `value`. Any other comparison is
      false. The zone is the unit's `:world_zone_id` (ClientZoneChange's zone, set by the zone
      instance); the parent chain is `BezgelorData.Store` `:zones` `parent_zone_id`.
      NexusForever names the type and has no check.
    * 37 RandomPercent ("Random check: Failed") - a roll of 1 to 100 compared with `value`
      (the 117 rows are all comparison 6, "<=": a `value`% chance). The client (case 0x25 of
      the switch) draws a double from its random source, multiplies it by the constant
      -100.0 (0x140b7a280) and compares `1 - (int)` of that, which is 1 to 100, with
      `value`. The roll is `:random_roll` on the unit (tests), else uniform. NexusForever
      names it and has no check.
    * 68 QuestObjective ("Quest objective requirement not met") - objective `value` (an
      index) of the quest `objectId` is complete (Equal) or not (NotEqual); any other
      comparison is false. The client's function (0x14049f460, slot 0x400) looks the quest up
      and asks FUN_1405510d0(quest, index): true for a Completed quest, else the objective's
      bit in the quest's progress record; no quest, or an index past the objectives, is false.
      2,132 conditions, `value` 0 to 5, 1,431 Equal and 701 NotEqual. Needs the quest log
      (`:quests`).
    * 94 QuestChecklistBit - the unit's own bit is set (Equal) or clear (NotEqual) in the
      progress of objective `value` (an index) of the quest `objectId`. The client's function
      (0x14049f5b0) reads the unit's QuestChecklistIdx (+0x35f8, as ServerEntityCreate sent it),
      finds the quest in the player's log (0x140552f50) and tests the bit (0x140551730 ->
      0x140611680: a checklist objective, `progress & (1 << idx)` for `idx` < 32); a quest the
      player does not have, or no unit, reads as clear. Read only with the unit's index on the
      unit (`:checklist_idx`, which `Zone.VisibilityGates` passes); without it the condition is
      unhandled as before, so the type is not in `@handled_types`.
    * 102 SpellEffect102 ("Spell effect requirements not met") - the unit has the spell
      effect `objectId` active (Equal) or has not (NotEqual); any other comparison is false.
      The client's function (case 0x66, FUN_1404a4fe0) walks the unit's list at +0x15d0 and
      compares each entry's id (vtable +0x30) with `objectId`; `value` isn't read. The
      ids are Spell4Effects ids, not Spell4 ids: 226 of the 290 distinct `objectId`s are
      Spell4Effects rows, only 34 are Spell4 ids (chance overlap in the low range), and
      where `value` is set it is the effect's own spell (row 5671: objectId 45137, a Spell4Effects
      row of Spell4 27173, `value` 27173). The server reads "the unit is under the effect's
      Spell4" (`:auras`), so an instant effect is never active.
    * 27 InTriggerVolume, 69 ChallengeRequirement, 160 Challenge160 and 293 Unknown293
      stay unhandled (see the registry entries): 27's slot in the client's manager is an
      empty stub that returns 0 (0x140001ba0) and 224 of the 318 distinct values name no
      WorldLocation2 row, so there is no volume table to test; 69 and 160 read fields of the
      client's challenge objects (+0x30 and +0x14, FUN_14048d530 / FUN_14049fbe0) whose meaning
      is not known; 293 reads a player statistic array by `objectId` (15 in the one row).
    * 40 Health ("Incorrect health") - the unit's health as a percentage of its maximum,
      compared with `value` by any comparison (`objectId` is 0 in all 406 rows). The client's
      function (FUN_1404a4d90, case 0x28 of the switch) calls the unit's vtable slots +0x40
      (health) and +0x48 (maximum health), forms `health * 100.0 / maximum` as a float
      (the constant at 0x140b7a0dc is 100.0) and runs the float compare FUN_1404a2010
      (the same comparison meanings as the integer one). A unit with no maximum has no
      percentage: only NotEqual holds, as a NaN compares. Spell 60902 (Medic Transfusion -
      Transfer) lasts while 24396 holds: health >= 30%. NexusForever names the type
      (`Health`) and has no check.
    * 133 Item2Family, 134 Item2Category and 137 item level (the item's power level)
      on a unit that carries an `:item` - the achievements for salvaging items of
      some family, category and level hold such a prerequisite as their objective.
      NexusForever names none of them.
    * 60 the unit's stacks of the aura Spell4 `objectId` that the other unit (`met?/3`)
      put on it, compared with `value` (stacks < 2, = 2, ...). Only that caster's
      applications count. With no other unit, Equal fails and NotEqual holds.
    * 108 PositionalRequirement - where the other unit (`met?/3`) stands round the unit:
      the PositionalRequirement row `objectId` (`angleCenter`, `angleRange`, degrees;
      `flags` bit 0 measures the unit round the other unit instead). The bearing is
      `atan2(ref.x - pos.x, ref.z - pos.z) - ref yaw`; it holds within `angleRange / 2`
      of `angleCenter`. Equal holds inside, NotEqual outside; with no other unit or no
      row, Equal fails and NotEqual holds.
    * 39 IsPlayer ("Incorrect player"), 56 CCState, 77 AnyCCState and 95 Distance, read
      from the client's switch (WildStar64.exe 0x1404a2100). 39 (case 0x27) compares the
      unit's type field (+0x80) with 0x14, the Player entity type (NexusForever
      `EntityType.Player`, 20). 56 (case 0x38) asks whether the unit's slot for CC state
      `value` (+0x2d8 + value * 16, 28 slots) is set: the unit is under that crowd control.
      77 (case 0x4d) asks the same of any of the 28 slots. For the three, Equal is the
      answer, NotEqual its negation, any other comparison false (the shared tail at
      0x1404a22ec); `objectId` is not read. 95 (case 0x5f) takes the squared distance
      between the unit and the other unit (`met?/3`; positions at +0x11e0), truncated to
      an integer, and compares it with `value * value` by any comparison (FUN_1404a2090);
      with no other unit only NotEqual holds. The AMP tooltips agree: No Remorse's "Snared
      Foes" is 56 with `value` 21 (Snare), Entrapment's "Snared or Rooted" 21 or 2 (Root),
      Empowered Attacks' "a Taunted foe" 13; Overpower's "under the effects of any CC" is
      77; Sunder's "on a player" 39; True Sight's "beyond 15m" and "15-25m" are 95 with
      ">= 15" and "< 25".
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Unit, Vital}

  require Logger

  @type_level 1
  @type_true_level 177
  @type_item_on_character 14
  @type_quest_objective_progress [22, 23, 33, 34, 35, 36]
  @type_in_sub_zone 26
  @type_random_percent 37
  @type_quest_objective 68
  @type_spell_effect 102
  @type_tradeskill_profession 19
  @type_race 2
  @type_class 3
  @type_quest_state 6
  @type_objective_active 43
  @type_checklist_bit 94
  @type_other_prerequisite 11
  @type_achievement_state 7
  @type_path 52
  @type_world 109
  @type_base_faction 250
  @type_purchased_title 288
  @type_under_spell 15
  @type_spell_obj 129
  @type_spell_obj_by_other 130
  @type_in_target_group 44
  @type_node_faction 4
  # Faction2 "Harvesting Nodes", the parent of the node factions.
  @harvesting_nodes 841
  @faction_group 3
  @type_in_combat 28
  @type_unknown50 50
  @type_unknown64 64
  @type_script_counter 76
  @type_stealth 116
  @type_public_event 117
  @type_public_event_objective 118
  @type_public_event_team 120
  @type_faction 243
  @type_vital 73
  @type_moving 87
  @type_spell_base_id 214
  @type_action_set_spell_base 221
  @type_creature_difficulty 179
  @type_difficulty 143
  @type_item_family 133
  @type_item_category 134
  @type_item_level 137
  @type_health 40
  @type_spell_stack 59
  @type_spell_stack_by_other 60
  @type_positional 108
  @type_eldan_augmentation 227
  @type_is_player 39
  @type_cc_state 56
  @type_any_cc_state 77
  @type_distance 95

  # The client's CC state slots (0x1404a2100 cases 0x38 and 0x4d: 28 of them).
  @cc_state_slots 28
  # NexusForever EntityType.Player, the unit type field the client compares (case 0x27).
  @entity_type_player 20
  @type_has_residence 241
  @type_dueling 204
  @type_is_pet 266
  @type_residence_owner 182
  @type_residence_plug_use 260
  @type_residence_neighbour 186
  @type_scavenger_hunt_unit 171

  # IsCreature (38, "Incorrect creature"): the unit's Creature2 id is (Equal) or is not (NotEqual) `value`.
  # In the data `objectId` is 0 in 1,155 of the type's 1,182 conditions and `value` is a Creature2 id in 1,154;
  # the client's own function (vtable 0x350 -> 0x14049ecc0) is not decompiled. The type stays out of
  # `@handled_types`: its 919 prerequisites (976 through OtherPrerequisite) are named by 982 damage, proxy and
  # aura rows, 100 AoE target rows and others, and checking them all would change those rows in both directions
  # (the guarded target rows land on everyone now, the rest never). It is checked only for the prerequisites
  # listed here, each with its reason:
  #   * 36882 (68096 or 71209, Super-Invulnotron): the target of Electrical Field 78985's Proxy row, Pillar
  #     Explosion 76981, which despawns the Energized Generator. Unchecked, any unit in the 8 m field set it off
  #     and the generator vanished without dying (bot run D3, vm1 r32c 2026-12-07).
  @type_is_creature 38
  @checked_is_creature [36_882]

  # Spell233 (client 0x14049d820) compares the selected rank against the required Spell4's rank.
  # Keep the other, unaudited uses unchanged. 36465 is Feedback's Tier 4 Glance proc gate.
  @type_spell_rank 233
  @checked_spell_rank [36_465]

  # Every type with a rule below (the semantic registry's consumers list,
  # apps/bezgelor_data/priv/semantics/prerequisites.json, names this module for them).
  @handled_types Enum.sort([
                   @type_level,
                   @type_true_level,
                   @type_race,
                   @type_class,
                   @type_quest_state,
                   @type_objective_active,
                   @type_achievement_state,
                   @type_other_prerequisite,
                   @type_under_spell,
                   @type_spell_obj,
                   @type_spell_obj_by_other,
                   @type_tradeskill_profession,
                   @type_in_target_group,
                   @type_in_combat,
                   @type_unknown50,
                   @type_path,
                   @type_unknown64,
                   @type_vital,
                   @type_world,
                   @type_stealth,
                   @type_public_event,
                   @type_public_event_objective,
                   @type_public_event_team,
                   @type_item_family,
                   @type_item_category,
                   @type_item_level,
                   @type_health,
                   @type_creature_difficulty,
                   @type_difficulty,
                   @type_spell_base_id,
                   @type_action_set_spell_base,
                   @type_faction,
                   @type_base_faction,
                   @type_spell_stack,
                   @type_spell_stack_by_other,
                   @type_positional,
                   @type_item_on_character,
                   @type_in_sub_zone,
                   @type_random_percent,
                   @type_quest_objective,
                   @type_spell_effect,
                   @type_eldan_augmentation,
                   @type_is_player,
                   @type_cc_state,
                   @type_any_cc_state,
                   @type_distance,
                   @type_has_residence,
                   @type_dueling,
                   @type_is_pet,
                   @type_residence_owner,
                   @type_residence_neighbour,
                   @type_residence_plug_use,
                   @type_scavenger_hunt_unit
                 ] ++ @type_quest_objective_progress)

  # PrerequisiteComparison as the client's evaluator reads it (WildStar64.exe
  # 1.7.8.16042, FUN_1404a2090 and its float twin FUN_1404a2010, called as
  # compare(comparison, actual, value)): 3 is "greater than" and 4 "greater than
  # or equal", 5 "less than" and 6 "less than or equal". NexusForever's enum
  # names 3 and 4 the other way round, and 5 and 6 likewise; the data agrees
  # with the client (116 level conditions "4, 50" would be unreachable at the
  # level cap read as "> 50"). See apps/bezgelor_data/priv/semantics/prerequisites.json.
  @equal 1
  @not_equal 2
  @greater 3
  @greater_or_equal 4
  @less 5
  @less_or_equal 6

  @eval_and 0
  @eval_or 1

  @doc "The class stance indexes whose prerequisites the player meets at this level."
  @spec stances(non_neg_integer(), pos_integer()) :: [non_neg_integer()]
  def stances(class, level) do
    case Store.get_class(class) do
      {:ok, row} ->
        unit = Unit.player_facts(%{class: class, level: level})

        for i <- 0..2,
            Map.get(row, :"spell4IdInnateAbilityActive0#{i}", 0) > 0 or Map.get(row, :"spell4IdInnateAbilityPassive0#{i}", 0) > 0,
            met?(Map.get(row, :"prerequisiteIdInnateAbility0#{i}", 0), unit),
            do: i

      :error ->
        []
    end
  end

  @doc "Does `unit` meet prerequisite `id`? 0 (no prerequisite) always does."
  @spec met?(non_neg_integer() | nil, map()) :: boolean()
  def met?(id, _unit) when id in [0, nil], do: true

  def met?(id, unit) do
    evaluate(id, unit)
  end

  @doc """
  Does `unit` meet prerequisite `id`, checked against `other` (the caster of the spell the check
  is for)? The types that compare two units (130) read `other`; the rest are as `met?/2`.
  """
  @spec met?(non_neg_integer() | nil, map(), map() | nil) :: boolean()
  def met?(id, unit, %{guid: guid} = other) do
    unit
    |> Map.put(:prerequisite_other, guid)
    |> Map.put(:prerequisite_other_unit, Map.take(other, [:position, :rotation, :residence_id, :difficulty]))
    |> then(&met?(id, &1))
  end
  def met?(id, unit, _other), do: met?(id, unit)

  @doc """
  Does every condition of prerequisite `id` have a rule here, through the entries an
  OtherPrerequisite (11) condition names? False for an unknown id. A damage or proxy row's
  target prerequisite is only checked when it does (`Spell.Caster`): those rows landed
  unconditionally before, so a condition with no rule keeps them landing rather than stopping
  them (`met?/2` itself reads such a condition as false).
  """
  @spec handled?(non_neg_integer() | nil) :: boolean()
  def handled?(id), do: handled?(id, 0)

  # Nesting is shallow in the data; the depth guard only stops a cycle.
  defp handled?(id, depth) when is_integer(id) and id > 0 and depth < 8 do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        Enum.all?(0..2, fn i ->
          case Map.get(entry, :"prerequisiteTypeId#{i}", 0) do
            0 -> true
            @type_other_prerequisite -> handled?(Map.get(entry, :"objectId#{i}", 0), depth + 1)
            @type_node_faction -> node_faction?(Map.get(entry, :"value#{i}", 0))
            @type_is_creature -> id in @checked_is_creature
            @type_spell_rank -> id in @checked_spell_rank
            type -> type in @handled_types
          end
        end)

      _ ->
        false
    end
  end

  defp handled?(_id, _depth), do: false

  defp evaluate(id, unit) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        conditions =
          for i <- 0..2,
              type = Map.get(entry, :"prerequisiteTypeId#{i}", 0),
              type != 0,
              do:
                {checked_type(id, type), Map.get(entry, :"prerequisiteComparisonId#{i}", 0),
                 Map.get(entry, :"objectId#{i}", 0), Map.get(entry, :"value#{i}", 0)}

        # The client reads only bit 0 of flags (FUN_1404a1ca0): clear AND, set OR.
        case Bitwise.band(Map.get(entry, :flags, 0), 1) do
          @eval_and -> Enum.all?(conditions, &(condition_met?(&1, unit) == true))
          @eval_or -> Enum.any?(conditions, &(condition_met?(&1, unit) == true))
        end

      :error ->
        false
    end
  end

  @doc """
  The conditions of entry `id` with what each evaluates to for `unit`: `true`,
  `false`, or `:unhandled` (a type or comparison this module has no rule for,
  or a handled type whose data the unit doesn't carry). `met?/2` reads
  `:unhandled` as false. Used by the semantic registry's generalisation test
  (docs/design/semantic-registry.md) to find rows the evaluator falls through on.
  Returns `:error` for an unknown id.
  """
  @spec trace(non_neg_integer(), map()) ::
          {:ok, non_neg_integer(), [{tuple(), boolean() | :unhandled}]} | :error
  def trace(id, unit) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        conditions =
          for i <- 0..2,
              type = Map.get(entry, :"prerequisiteTypeId#{i}", 0),
              type != 0,
              do:
                {checked_type(id, type), Map.get(entry, :"prerequisiteComparisonId#{i}", 0),
                 Map.get(entry, :"objectId#{i}", 0), Map.get(entry, :"value#{i}", 0)}

        {:ok, Map.get(entry, :flags, 0), Enum.map(conditions, &{&1, condition_met?(&1, unit)})}

      :error ->
        :error
    end
  end

  @doc """
  The unit keys the clauses above read, as `%{required: keys, optional: keys}`:
  `required` are the keys a clause pattern-matches (a unit without one falls
  through to `:unhandled`), `optional` the keys read with a default. Kept
  beside the clauses and checked against them by a test, so a clause that asks
  for a key the player unit does not provide fails the build's tests; every
  required key is on `BezgelorWorld.Spell.Unit.player_facts/2`'s player unit.
  """
  @spec read_keys() :: %{required: [atom()], optional: [atom()]}
  def read_keys do
    %{
      required: [
        :level,
        :race,
        :class,
        :quests,
        :achievements,
        :titles,
        :world_id,
        :world_zone_id,
        :path,
        :item
      ],
      optional: [
        :abilities,
        :action_set,
        :ability_tiers,
        :amps,
        :amp_ids,
        :auras,
        :aura_stacks,
        :aura_casters,
        :aura_caster_stacks,
        :prerequisite_other_unit,
        :position,
        :rotation,
        :prerequisite_other,
        :class,
        :vitals,
        :tradeskills,
        :in_combat?,
        :stealthed?,
        :public_events,
        :public_event_objectives,
        :public_event_teams,
        :creature_difficulty,
        :difficulty,
        :creature_id,
        :faction,
        :health,
        :max_health,
        :items,
        :character_id,
        :random_roll,
        :type,
        :entity_type,
        :cc_states,
        :dueling?,
        :zone_residence,
        :hunt_units,
        :script_counters,
        :checklist_idx
      ]
    }
  end

  @doc "The prerequisite types this module has a rule for."
  @spec handled_types() :: [pos_integer()]
  def handled_types, do: @handled_types

  # Faction (4) on a gathering node (the moduledoc); any other faction value is unhandled.
  defp condition_met?({@type_node_faction, comparison, _object_id, value}, unit) do
    if node_faction?(value),
      do: compare_value(comparison, Map.get(unit, :faction), value),
      else: :unhandled
  end

  # InTargetGroup (44): the unit's Creature2 in TargetGroup `value`, or its faction in a faction
  # group (the moduledoc). A player is in none of the creature groups.
  defp condition_met?({@type_in_target_group, comparison, _object_id, group}, unit) do
    in_group? = in_target_group?(unit, group)

    case comparison do
      @equal -> in_group?
      @not_equal -> not in_group?
      _ -> :unhandled
    end
  end

  defp condition_met?({@type_spell_base_id, comparison, object_id, _value}, unit),
    do: compare_membership(comparison, object_id, Map.get(unit, :abilities, []))

  defp condition_met?({@type_action_set_spell_base, comparison, object_id, _value}, unit),
    do: compare_membership(comparison, object_id, Map.get(unit, :action_set, []))

  defp condition_met?({:spell_rank, comparison, spell4_id, _value}, unit) do
    case Store.get(:spells, spell4_id) do
      {:ok, %{base_spell_id: base, tier_index: required}} ->
        rank = Map.get(Map.get(unit, :ability_tiers, %{}), base, 1)
        yes_no(comparison, rank >= required)

      :error ->
        false
    end
  end

  defp condition_met?({@type_vital, comparison, vital, value}, unit),
    do: compare_value(comparison, Vital.value(unit, vital), value)

  defp condition_met?({@type_under_spell, comparison, _object_id, spell4_id}, unit),
    do: compare_membership(comparison, spell4_id, Map.get(unit, :auras, []))

  # SpellObj (129): the unit has an active spell in Spell4Group `objectId`.
  # The client (WildStar64.exe 0x1404a2b5a, case 129 of the switch at
  # 0x1404a2100) walks the unit's spell list (+0x15c8) and asks the spell
  # table (vtable +0x38) whether each spell is in group `objectId`; Equal is
  # "one is", NotEqual "none is"; `value` isn't read. Sprint's speed rows
  # 22421 / 22422 test group 539, which holds only "Item Special - Sprinter"
  # 52950 (list 1317): +50% without it, +65% with it.
  defp condition_met?({@type_spell_obj, comparison, group, _value}, unit) do
    in_group? = Enum.any?(Map.get(unit, :auras, []), &(group in Store.get_spell4_groups(&1)))

    case comparison do
      @equal -> in_group?
      @not_equal -> not in_group?
      _ -> :unhandled
    end
  end

  # Spell130: a spell of group `objectId` on the unit that the other unit cast (the moduledoc).
  defp condition_met?({@type_spell_obj_by_other, comparison, group, _value}, unit) do
    other = Map.get(unit, :prerequisite_other)

    cast_by_other? =
      other != nil and
        Enum.any?(Map.get(unit, :aura_casters) || [], fn {spell4_id, caster} ->
          caster == other and group in Store.get_spell4_groups(spell4_id)
        end)

    case comparison do
      @equal -> cast_by_other?
      @not_equal -> not cast_by_other?
      _ -> :unhandled
    end
  end

  # Unknown50 (NexusForever's name): every use names a Spell4 (Spell Surge's
  # 20118 "not 47439", Stealth's 16152/16153 the AMP 59389); read as
  # UnderSpell (designed).
  defp condition_met?({@type_unknown50, comparison, _object_id, spell4_id}, unit),
    do:
      compare_membership(
        comparison,
        spell4_id,
        Map.get(unit, :auras, []) ++ Map.get(unit, :amps, [])
      )

  # EldanAugmentation227: the AMP `objectId` (an EldanAugmentation id) is among the unit's
  # active AMPs (`:amp_ids`); see the moduledoc for the client's function.
  defp condition_met?({@type_eldan_augmentation, comparison, amp_id, _value}, unit),
    do: compare_membership(comparison, amp_id, Map.get(unit, :amp_ids) || [])

  # 241: the player owns a house (the housing portal's Report Home, the house
  # account items). A lookup in the database; only casts and items name it.
  defp condition_met?({@type_has_residence, comparison, _object_id, _value}, unit) do
    case Map.get(unit, :character_id) do
      cid when is_integer(cid) -> yes_no(comparison, BezgelorWorld.Housing.residence_of(cid) != nil)
      _ -> false
    end
  end

  # 204: the player is in an active duel (blows land). Not a player: nothing holds.
  defp condition_met?({@type_dueling, comparison, _object_id, _value}, unit),
    do: is_integer(Map.get(unit, :character_id)) and yes_no(comparison, Map.get(unit, :dueling?) == true)

  # 266: the unit is a pet (entity type 24 or 25).
  defp condition_met?({@type_is_pet, comparison, _object_id, _value}, unit),
    do: yes_no(comparison, Map.get(unit, :entity_type) in [24, 25])

  # 182, 186 and 260 ask about the player and the residence the other unit (a
  # house, plug or decor) belongs to, as the housing zone holds it
  # (`:zone_residence`): no database in the zone's evaluation. 182 and 260: the
  # player owns it (260 is plug use; the game also lets others use some plugs by
  # the plug's flags and the house's privacy, not followed here). 186: the
  # player is its neighbour or roommate. Not a player, or no residence: nothing
  # holds.
  defp condition_met?({type, comparison, _object_id, _value}, unit)
       when type in [@type_residence_owner, @type_residence_neighbour, @type_residence_plug_use] do
    case other_residence(unit) do
      {%{neighbours: neighbours}, cid} when type == @type_residence_neighbour ->
        yes_no(comparison, Map.has_key?(neighbours, cid))

      {%{owner_id: owner}, cid} ->
        yes_no(comparison, owner == cid)

      nil ->
        false
    end
  end

  # 171 scavenger hunt unit: the other unit is one of the clue units of the player's started
  # Explorer scavenger hunts (the ServerPathExplorerScavengerHuntClueAddUnitList lists, until the clue
  # is removed). Its Creature2 rows (all hunt targets) use it for their highlighted anim state.
  defp condition_met?({@type_scavenger_hunt_unit, comparison, _object_id, _value}, unit) do
    held? = MapSet.member?(Map.get(unit, :hunt_units) || MapSet.new(), Map.get(unit, :prerequisite_other))
    compare_value(comparison, held?, true)
  end

  # Spell59: the unit's stack count of the aura Spell4 `objectId` compared
  # with `value` (the moduledoc's evidence: Discharge's 33154 / 32921 on
  # Power Charge 42569, stacks < 2 to add one, Equal 2 to spend them).
  # :aura_stacks is the count; without it a listed aura counts 1 (an
  # unstacked aura and a unit the zone hasn't given the map to).
  # 60: the unit's stacks of aura `spell4_id` that the other unit put on it (the moduledoc).
  defp condition_met?({@type_spell_stack_by_other, comparison, spell4_id, value}, unit) do
    case Map.get(unit, :prerequisite_other) do
      nil when comparison == @not_equal ->
        true

      nil ->
        false

      other ->
        stacks = Map.get(Map.get(unit, :aura_caster_stacks) || %{}, {spell4_id, other}, 0)
        compare_value(comparison, stacks, value)
    end
  end

  # PositionalRequirement (108): the other unit round the unit (the moduledoc).
  defp condition_met?({@type_positional, comparison, object_id, _value}, unit) do
    case {comparison, positioned?(unit, Map.get(unit, :prerequisite_other_unit), object_id)} do
      {@equal, inside?} -> inside? == true
      {@not_equal, inside?} -> inside? != true
      _ -> :unhandled
    end
  end

  # IsPlayer (39), CCState (56), AnyCCState (77): yes/no answers (the moduledoc).
  defp condition_met?({@type_is_player, comparison, _object_id, _value}, unit),
    do: yes_no(comparison, Map.get(unit, :type) == :player or Map.get(unit, :entity_type) == @entity_type_player)

  defp condition_met?({@type_cc_state, comparison, _object_id, state}, unit),
    do: yes_no(comparison, state in 0..(@cc_state_slots - 1) and state in (Map.get(unit, :cc_states) || []))

  defp condition_met?({@type_any_cc_state, comparison, _object_id, _value}, unit),
    do: yes_no(comparison, Enum.any?(Map.get(unit, :cc_states) || [], &(&1 in 0..(@cc_state_slots - 1))))

  # Distance (95): the squared distance to the other unit against `value` squared.
  defp condition_met?({@type_distance, comparison, _object_id, value}, unit) do
    case {Map.get(unit, :position), Map.get(Map.get(unit, :prerequisite_other_unit) || %{}, :position)} do
      {{x1, y1, z1}, {x2, y2, z2}} ->
        squared = (x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1) + (z2 - z1) * (z2 - z1)
        compare_value(comparison, trunc(squared), value * value)

      _ ->
        comparison == @not_equal
    end
  end

  defp condition_met?({@type_spell_stack, comparison, spell4_id, value}, unit) do
    stacks = Map.get(unit, :aura_stacks) || stacks_from_auras(unit)
    compare_value(comparison, Map.get(stacks, spell4_id, 0), value)
  end

  # Unknown64: objectId a resource slot (0..7, Vital Resource0 = 5 + slot),
  # value the amount: Spell Surge's buff persists while Spell Power (slot 4)
  # is above 25 (36425). Designed reading.
  defp condition_met?({@type_unknown64, comparison, slot, value}, unit),
    do: compare_value(comparison, Vital.value(unit, 5 + slot), value)

  # Faction243 / BaseFaction250 (NexusForever names): the unit's faction
  # (Dominion 166, Exile 167) compared with the value. The Engineer's bots pick
  # their faction's model this way (30100 Dominion, 30101 Exile).
  defp condition_met?({type, comparison, _object_id, value}, unit)
       when type in [@type_faction, @type_base_faction],
       do: compare_value(comparison, Map.get(unit, :faction), value)

  # Stealth (116): the unit is (not) stealthed.
  defp condition_met?({@type_stealth, comparison, _object_id, _value}, unit) do
    stealthed? = Map.get(unit, :stealthed?, false)

    case comparison do
      @equal -> stealthed?
      @not_equal -> not stealthed?
      _ -> :unhandled
    end
  end

  # PublicEvent (117): the event is one the client knows (FUN_1404a0540 looks it
  # up and returns the result for Equal, its negation for NotEqual, 0 for any
  # other comparison; the value isn't read).
  defp condition_met?({@type_public_event, comparison, event_id, _value}, unit) do
    known? = Enum.member?(Map.get(unit, :public_events, []), event_id)

    case comparison do
      @equal -> known?
      @not_equal -> not known?
      _ -> false
    end
  end

  # PublicEventObjective (118): the objective's status (0 when its event isn't
  # known and active) against the value (FUN_1404a0590; PublicEventStatus 0
  # Inactive, 1 Active, 2 Succeeded, 3 Failed).
  defp condition_met?({@type_public_event_objective, comparison, objective_id, status}, unit) do
    actual = unit |> Map.get(:public_event_objectives, %{}) |> Map.get(objective_id, 0)

    case comparison do
      @equal -> actual == status
      @not_equal -> actual != status
      _ -> false
    end
  end

  # PublicEventTeam (120): FUN_1404a0760 looks the event up, requires it active
  # (event vtable +0x68), then holds when `value` is 0 or the joined team (event
  # vtable +0x170, Lua GetJoinedTeam) equals `value`; Equal returns that,
  # NotEqual its negation, any other comparison 0. `:public_event_teams` holds
  # only the active events the player is in, so a missing event reads as false.
  defp condition_met?({@type_public_event_team, comparison, event_id, team}, unit) do
    holds? =
      case unit |> Map.get(:public_event_teams, %{}) |> Map.get(event_id) do
        nil -> false
        joined -> team == 0 or joined == team
      end

    case comparison do
      @equal -> holds?
      @not_equal -> not holds?
      _ -> false
    end
  end

  defp condition_met?({@type_in_combat, comparison, _object_id, _value}, unit) do
    in_combat? = Map.get(unit, :in_combat?, false)

    case comparison do
      @equal -> in_combat?
      @not_equal -> not in_combat?
      _ -> :unhandled
    end
  end

  # Prerequisites about an item (the salvage achievements' objectives): the item is
  # on the unit as `:item`, a row of the items table
  defp condition_met?({@type_item_family, comparison, family, _value}, %{item: item}),
    do: compare_value(comparison, item.family_id, family)

  defp condition_met?({@type_item_category, comparison, category, _value}, %{item: item}),
    do: compare_value(comparison, item.category_id, category)

  defp condition_met?({@type_item_level, comparison, _object_id, value}, %{item: item}),
    do: compare_value(comparison, item.power_level || 0, value)

  # Health (40): the health percentage (FUN_1404a4d90) against `value`.
  defp condition_met?({@type_health, comparison, _object_id, value}, %{
         health: health,
         max_health: max
       })
       when is_number(health) and is_number(max) do
    # With no maximum the quotient is NaN (or infinite): ordered comparisons fail, "not equal" holds.
    if max > 0,
      do: compare_value(comparison, health * 100.0 / max, value),
      else: comparison == @not_equal
  end

  # Difficulty (named only in NexusForever): the difficulty of the content the unit is in equals `value`, 0 normal
  # and 1 veteran. All 113 conditions use Equal; 30 name 1, 6 name 0 (one more with an objectId). The rows it
  # gates come in pairs that differ by tier: the Protogames Academy bosses' Moment of Opportunity is Vulnerability
  # for 10 s under value 0 and for 5 s under value 1 (Spell4 76107, effects 197092 and 213406), and the dungeon
  # guide gives 10 s on normal. Known for a unit of an encounter (`Script.Encounter` sets it on its boss). A unit
  # without one that an encounter's unit casts at (a player hit by the boss) is checked at the caster's difficulty
  # (`met?/3`'s other unit): with the type handled, a row's target prerequisite is checked
  # (`Spell.Caster.target_apply?/3`), and a player, who has no difficulty of their own, met neither of a pair
  # (Stormtalon's 39681: damage rows 88261 for 0, 186546 for 1), so neither landed. With no difficulty on either
  # unit the condition stays unhandled. Designed (docs/design/designed-values.md, "Difficulty prerequisite").
  defp condition_met?({@type_difficulty, @equal, _object_id, value}, unit) do
    other = Map.get(unit, :prerequisite_other_unit) || %{}

    case {Map.get(unit, :difficulty), Map.get(other, :difficulty)} do
      {d, _} when is_integer(d) -> d == value
      {_, d} when is_integer(d) -> d == value
      _ -> :unhandled
    end
  end

  defp condition_met?({@type_creature_difficulty, comparison, difficulty, _value}, unit) do
    case Map.get(unit, :creature_difficulty) do
      nil -> false
      actual -> compare_value(comparison, actual, difficulty)
    end
  end

  # The client (FUN_14049f0f0) compares the player's tier in the row's
  # tradeskill (0 without it) with the TradeskillTier row's own tier; the
  # condition's `value` isn't read. A missing row fails.
  defp condition_met?({@type_tradeskill_profession, comparison, tier_id, _value}, unit) do
    known = Map.get(unit, :tradeskills, %{})

    case BezgelorData.Tradeskills.tier_row(tier_id) do
      %{tradeSkillId: ts, tier: tier} -> compare_value(comparison, Map.get(known, ts, 0), tier)
      nil -> false
    end
  end

  # ItemOnCharacter (14): the item `value` is equipped or in the bags.
  defp condition_met?({@type_item_on_character, comparison, _object_id, item_id}, unit) do
    case item_ids(unit) do
      nil ->
        :unhandled

      items ->
        has? = item_id in items

        case comparison do
          @equal -> has?
          @not_equal -> not has?
          _ -> false
        end
    end
  end

  # InSubZone (26): the unit's WorldZone is `value` or inside it.
  defp condition_met?({@type_in_sub_zone, comparison, _object_id, zone_id}, %{
         world_zone_id: current
       })
       when is_integer(current) do
    inside? = zone_id in zone_and_parents(current, 0)

    case comparison do
      @equal -> inside?
      @not_equal -> not inside?
      _ -> false
    end
  end

  # RandomPercent (37): a roll of 1 to 100 against `value`.
  defp condition_met?({@type_random_percent, comparison, _object_id, value}, unit),
    do: compare_value(comparison, Map.get(unit, :random_roll) || :rand.uniform(100), value)

  # QuestObjective (68): objective index `value` of quest `objectId` is complete.
  defp condition_met?({@type_quest_objective, comparison, quest_id, index}, %{quests: log}) do
    complete? = BezgelorWorld.Quest.QuestLog.objective_complete?(log, quest_id, index)

    case comparison do
      @equal -> complete?
      @not_equal -> not complete?
      _ -> false
    end
  end

  # QuestObjective0-5 (22, 23, 33-36): the progress of objective 0-5 of quest `objectId`.
  defp condition_met?({type, comparison, quest_id, value}, %{quests: log})
       when type in @type_quest_objective_progress do
    index = Enum.find_index(@type_quest_objective_progress, &(&1 == type))

    compare_value(
      comparison,
      BezgelorWorld.Quest.QuestLog.objective_progress(log, quest_id, index),
      value
    )
  end

  # SpellEffect102: the Spell4Effects row `objectId` is active on the unit, that is its Spell4 is an
  # aura of the unit.
  defp condition_met?({@type_spell_effect, comparison, effect_id, _value}, unit) do
    active? =
      case Store.get(:spell4_effects, effect_id) do
        {:ok, %{spellId: spell4_id}} -> spell4_id in Map.get(unit, :auras, [])
        _ -> false
      end

    case comparison do
      @equal -> active?
      @not_equal -> not active?
      _ -> false
    end
  end

  # NexusForever PrerequisiteCheckLevel / Race / Class (race and class are on
  # the units quest checks build, see Zone.PlayerQuests).
  defp condition_met?({@type_level, comparison, _object_id, value}, %{level: level})
       when is_integer(level),
       do: compare_value(comparison, level, value)

  # TrueLevel (177, "True level requirement not met"): the unit's own level, which a level scaling
  # would not change (`:true_level` when the unit carries one; Bezgelor scales no level, so it is
  # `:level`). Prerequisite 27883 (TrueLevel >= 30) is the CasterApply of the knock-downs and
  # roots of 59 creature telegraphs (Warpig Barbed Charge, Girrok Hurl Boulder): a creature below
  # level 30 hits without them. Quests 10642/10643 ask for TrueLevel 50.
  defp condition_met?({@type_true_level, comparison, _object_id, value}, %{level: level} = unit)
       when is_integer(level),
       do: compare_value(comparison, Map.get(unit, :true_level) || level, value)

  defp condition_met?({@type_race, comparison, _object_id, value}, %{race: race})
       when comparison in [@equal, @not_equal] and is_integer(race),
       do: compare_value(comparison, race, value)

  defp condition_met?({@type_class, comparison, _object_id, value}, %{class: class})
       when comparison in [@equal, @not_equal] and is_integer(class),
       do: compare_value(comparison, class, value)

  # OtherPrerequisite: another entry met, or not met with NotEqual. The client
  # (FUN_1404a2100, case 11) negates only for comparison 2 and reads every other
  # comparison, 0 included (22 rows), as Equal; NexusForever fails those.
  # A nested id that names no row (0 in 2457, 2461, ...) is not met: the client
  # looks it up and fails, where met?/2 treats 0 as "no prerequisite".
  defp condition_met?({@type_other_prerequisite, @not_equal, id, _value}, unit),
    do: not nested_met?(id, unit)

  defp condition_met?({@type_other_prerequisite, _comparison, id, _value}, unit),
    do: nested_met?(id, unit)

  # QuestState: the quest's state equal / not equal to the value. Needs the
  # player's quest log on the unit (`:quests`, a `BezgelorWorld.Quest.QuestLog`).
  # As the client reads it (FUN_14049f690 with FUN_1405fbc40): a quest the
  # player doesn't have is state 0, and Botched, Mentioned, Abandoned and
  # Ignored (4-7) count as 0 too, so "Equal 0" means "not taken" (103 quests use
  # it, e.g. the pair 4830/4834 that exclude each other). NexusForever compares
  # the raw state, where a missing quest never equals 0.
  defp condition_met?({@type_quest_state, comparison, quest_id, value}, %{quests: log})
       when comparison in [@equal, @not_equal] do
    state = client_quest_state(BezgelorWorld.Quest.QuestLog.quest_state(log, quest_id))
    if comparison == @equal, do: state == value, else: state != value
  end

  # IsObjectiveActive (NexusForever names the type, no check): the quest (`object`) is
  # Accepted and its objective at index `value` is the one the player is on - unfinished
  # and not held back by a sequential step before it. The three QuestAdvanceObjective rows
  # of Spell4 40566 (quest 7635, steps 1, 3 and 5; prerequisites 14623-14625, value
  # 1, 3, 5) are told apart only by it.
  defp condition_met?({@type_objective_active, comparison, quest_id, value}, %{quests: log})
       when comparison in [@equal, @not_equal] do
    active? = BezgelorWorld.Quest.QuestLog.objective_active?(log, quest_id, value)
    if comparison == @equal, do: active?, else: not active?
  end

  # QuestChecklistBit (94, see the moduledoc): the unit's bit in objective `index` of the quest.
  defp condition_met?(
         {@type_checklist_bit, comparison, quest_id, index},
         %{quests: %BezgelorWorld.Quest.QuestLog{quests: quests}, checklist_idx: bit}
       )
       when comparison in [@equal, @not_equal] do
    set? =
      with %{} = quest <- Map.get(quests, quest_id),
           {:ok, info} <- BezgelorWorld.Quest.Info.get(quest_id),
           %{} = objective <- Enum.at(info.objectives, index) do
        BezgelorWorld.Quest.QuestLog.checklist_bit?(quest, objective, index, bit)
      else
        _ -> false
      end

    if comparison == @equal, do: set?, else: not set?
  end

  # The checks achievements read (the unit is `BezgelorWorld.Progress.Engine`'s):

  # (BaseFaction 250 is handled with Faction 243 above.)

  # NexusForever PrerequisiteCheckPath: the active path (`value`) equals the
  # unit's; NotEqual (14 rows) as the client reads it (FUN_14049fd50).
  defp condition_met?({@type_path, comparison, _object_id, value}, %{path: path})
       when comparison in [@equal, @not_equal] and is_integer(path),
       do: compare_value(comparison, path, value)

  # AchievementState (WildStar64.exe 0x14049f770, case 7 of 0x1404a2100): the completion of
  # achievement `objectId` (1 completed, 0 not) compared with `value`: Equal ==, NotEqual !=,
  # any other comparison false. 397 of the 1096 conditions are "== 0" (not completed):
  # "Learning Your Trades" (9019, 9022, 9023, 9024) is for characters without any Novice
  # tradeskill achievement. NexusForever's check ignores `value` and reads Equal as completed.
  defp condition_met?({@type_achievement_state, comparison, achievement_id, value}, %{
         achievements: done
       })
       when comparison in [@equal, @not_equal] do
    completed = if achievement_id in done, do: 1, else: 0
    compare_value(comparison, completed, value)
  end

  # NexusForever PrerequisiteCheckPurchasedTitle: the title `objectId` is (not) owned.
  defp condition_met?({@type_purchased_title, comparison, title_id, _value}, %{titles: titles})
       when comparison in [@equal, @not_equal],
       do: compare_membership(comparison, title_id, titles)

  # WorldRequirement (not in NexusForever): the unit is (not) in the World
  # `objectId`. Achievements use it to keep a kill count out of instances and
  # battlegrounds; only the first world of an entry is read.
  defp condition_met?({@type_world, comparison, world_id, _value}, %{world_id: current})
       when comparison in [@equal, @not_equal] and is_integer(current),
       do: compare_value(comparison, current, world_id)

  # Unknown76 (NexusForever names it only; the client always fails it, so the server decides):
  # read here as a counter an encounter script keeps on the unit, `objectId` naming it and
  # `value` compared with it. Hypothesis from retail combat logs: Blade-Wind's Shock (40599)
  # picks its damage tier with 13638 = 1..4, and its damage steps down as the Thundercall
  # Channelers die, so 13638 counts the Channelers alive (StormtalonsLair.BladeWind sets it).
  # A unit no script gave that counter falls through to `:unhandled`, as before; the type is
  # not in `@handled_types`, so the target prerequisites that use it stay unchecked.
  defp condition_met?({@type_script_counter, comparison, counter, value}, unit) do
    case Map.get(unit, :script_counters, %{}) do
      %{^counter => n} ->
        compare_value(comparison, n, value)

      _ ->
        Logger.debug("Unhandled prerequisite type 76 (no script counter #{counter})")
        :unhandled
    end
  end

  # IsCreature (38) in a prerequisite of `@checked_is_creature`: the unit's Creature2 id against `value`. A player
  # has none: Equal fails, NotEqual holds.
  defp condition_met?({:is_creature, comparison, _object_id, creature_id}, unit)
       when comparison in [@equal, @not_equal],
       do: compare_value(comparison, Map.get(unit, :creature_id), creature_id)

  # Type 87, "is moving" (Equal) or not (NotEqual): Hoverboard Sprint Visual lasts on it (9185).
  # Answered only for a unit whose zone says (`moving?`, a hoverboard rider, `Zone.BoardTrail`); not in
  # `@handled_types`, and unhandled for everyone else as before.
  defp condition_met?({@type_moving, comparison, _object_id, _value}, %{moving?: moving?})
       when comparison in [@equal, @not_equal] and is_boolean(moving?),
       do: moving? == (comparison == @equal)

  defp condition_met?({type, _comparison, _object_id, _value}, _unit) do
    Logger.debug("Unhandled prerequisite type #{type}")
    :unhandled
  end

  # A condition's type as the clauses read it, for the scoped types.
  defp checked_type(id, @type_is_creature) when id in @checked_is_creature, do: :is_creature
  defp checked_type(id, @type_spell_rank) when id in @checked_spell_rank, do: :spell_rank
  defp checked_type(_id, type), do: type

  # A WorldZone and the zones it is inside (parentZoneId), the zone itself first.
  defp zone_and_parents(0, _depth), do: []
  defp zone_and_parents(_zone_id, 16), do: []

  defp zone_and_parents(zone_id, depth) do
    case Store.get(:zones, zone_id) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
        [zone_id | zone_and_parents(parent, depth + 1)]

      _ ->
        [zone_id]
    end
  end

  # The item ids on the character: `:items` (a set), else the saved inventory of `:character_id`.
  defp item_ids(%{items: items}), do: items

  defp item_ids(%{character_id: id}) when is_integer(id) do
    model = BezgelorWorld.Inventory.load(id)

    for {location, bag} <- model.bags,
        location in [0, 1],
        {_index, item} <- bag.items,
        into: MapSet.new(),
        do: item.item_id
  end

  defp item_ids(_unit), do: nil

  # A unit without :aura_stacks: each aura it lists counts 1.
  defp stacks_from_auras(unit) do
    unit |> Map.get(:auras, []) |> Enum.uniq() |> Map.new(&{&1, 1})
  end

  defp nested_met?(id, _unit) when id in [0, nil], do: false
  defp nested_met?(id, unit), do: met?(id, unit)

  defp client_quest_state(state) when state in [1, 2, 3], do: state
  defp client_quest_state(_state), do: 0

  # Is the other unit within PositionalRequirement `id`'s cone round the unit? nil when it can't
  # be told (no other unit, no position or yaw, no row). Flags bit 0 swaps the two units.
  defp positioned?(unit, %{position: _, rotation: _} = other, id) do
    with %{angleCenter: center, angleRange: range} = row <- Store.positional_requirement(id),
         {ref, pos} = if(Bitwise.band(Map.get(row, :flags, 0), 1) == 1, do: {other, unit}, else: {unit, other}),
         %{position: {rx, _, rz}, rotation: {yaw, _, _}} when is_number(yaw) <- ref,
         %{position: {px, _, pz}} <- pos do
      bearing = (:math.atan2(rx - px, rz - pz) - yaw) * 180 / :math.pi()
      angle_apart(bearing, center) <= range / 2
    else
      _ -> nil
    end
  end

  defp positioned?(_unit, _other, _id), do: nil

  defp angle_apart(a, b) do
    d = :math.fmod(a - b, 360.0)
    d = if d < 0, do: d + 360.0, else: d
    min(d, 360.0 - d)
  end

  defp node_faction?(faction),
    do: match?({:ok, %{faction2IdParent: @harvesting_nodes}}, BezgelorData.Store.get_faction2(faction))

  defp in_target_group?(unit, group) do
    case BezgelorData.Store.get(:target_groups, group) do
      {:ok, %{type: @faction_group} = row} ->
        faction = Map.get(unit, :faction)
        faction not in [nil, 0] and faction in for(i <- 0..6, do: Map.get(row, :"data#{i}", 0))

      _ ->
        creature_id = Map.get(unit, :creature_id)
        is_integer(creature_id) and creature_id in BezgelorData.Paths.target_group_creatures(group)
    end
  end

  defp compare_membership(@equal, object_id, set), do: object_id in set
  defp compare_membership(@not_equal, object_id, set), do: object_id not in set
  defp compare_membership(_comparison, _object_id, _set), do: :unhandled

  # The client's shared tail for yes/no checks (0x1404a22ec): Equal the answer, NotEqual its
  # negation, any other comparison false.
  defp yes_no(@equal, answer), do: answer
  defp yes_no(@not_equal, answer), do: not answer
  defp yes_no(_comparison, _answer), do: false
  # The zone's residence, when the other unit belongs to it, with the player's character id.
  defp other_residence(unit) do
    with cid when is_integer(cid) <- Map.get(unit, :character_id),
         %{residence_id: rid} when is_integer(rid) <- Map.get(unit, :prerequisite_other_unit),
         %{id: ^rid} = residence <- Map.get(unit, :zone_residence) do
      {residence, cid}
    else
      _ -> nil
    end
  end

  defp compare_value(@equal, actual, value), do: actual == value
  defp compare_value(@not_equal, actual, value), do: actual != value
  defp compare_value(@greater_or_equal, actual, value), do: actual >= value
  defp compare_value(@greater, actual, value), do: actual > value
  defp compare_value(@less_or_equal, actual, value), do: actual <= value
  defp compare_value(@less, actual, value), do: actual < value
  defp compare_value(_comparison, _actual, _value), do: :unhandled
end
