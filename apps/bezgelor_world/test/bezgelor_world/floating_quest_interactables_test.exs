defmodule BezgelorWorld.FloatingQuestInteractablesTest do
  @moduledoc """
  Quest objects a player can never reach. The capture puts some quest units on something the
  world data does not have, most often the deck of a ship the capture never saw: the Ship
  Controls of "Last Resistance" (bez-in1x) and of Camp Icefury (bez-ujtb) floated 6 m up, and the
  client offers the click only within 5 m.

  For every captured simple object (entity types 10 and 32) that a quest of level 15 or below
  uses (a non-kill objective's target group or a type 12 objective's unit, or a quest giver or
  receiver), its height above the client's terrain (`BezgelorData.Terrain`, after the designed
  moves of `designed_spawn_moves.json`) must be either:

    * at most 4.5 m: the client's 5 m reach still gets to it from the ground below, or
    * fixed by a designed move (`DesignedSpawns.apply_moves/2`), or
    * documented below with a reason.

  The terrain is only the ground: buildings, docks, cities and water are not in it, so most
  documented units stand on something real. `:needs_evidence` marks the ones that probably stand
  on something missing (an uncaptured ship) but where nothing independent says where the ground
  is; the rule for a move is in docs/design/designed-values.md ("Designed spawns").
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Store, Terrain}
  alias BezgelorWorld.DesignedSpawns

  @moduletag :terrain

  @max_level 15
  @reach 4.5
  @simple [10, 32]
  @kill 2
  @activate_unit 12
  @creature_list 1

  # {world_id, creature_id} => {kind, reason}
  @exceptions %{
    {22, 9_879} =>
      {:proven,
       "Exile Communications Relay (Q3162): a captured unit (23925) stands beside it at its height"},
    {22, 25_214} => {:by_design, "Ripe Bingberry: grows in the orchard trees"},
    {22, 25_414} => {:unverified, "Aurin Portal invisible box (Q5650): an invisible trigger"},
    {22, 30_552} => {:unverified, "Doorbell 1 (Q6644), Copperworth Village: on a house"},
    {22, 52_999} => {:unverified, "Poison Vent (Q6652)"},
    {51, 16_637} =>
      {:needs_evidence,
       "Protostar Reactor Core (Q4525): on the Protostar transport ship (16635, 16765, 16766), never captured"},
    {51, 16_737} =>
      {:needs_evidence, "Port Coolant Vent (Q4525): on the uncaptured Protostar transport ship"},
    {51, 16_762} =>
      {:needs_evidence,
       "Starboard Coolant Vent (Q4525): on the uncaptured Protostar transport ship"},
    {51, 18_622} =>
      {:unverified, "Radio Transmitter (Q4926): its objective marker is at its own height"},
    {51, 19_262} => {:unverified, "Galeras quest giver (Q5204)"},
    {51, 19_307} => {:unverified, "Fallen Mercenary, quest giver (Algoroc)"},
    {51, 19_709} =>
      {:unverified,
       "Automated Targeting Console (Q4761): its objective marker is at its own height"},
    {51, 20_791} => {:by_design, "Flying Whimfiber (Q5183): flies"},
    {51, 20_870} => {:by_design, "Circle Flying Whimfiber (Q5183): flies"},
    {51, 20_875} => {:by_design, "Circle Flying Whimfiber 2 (Q5183): flies"},
    {51, 21_034} => {:unverified, "Secret Dominion Plans (Q5206)"},
    {51, 23_464} =>
      {:unverified, "Control Panel (Q4910): its objective marker is at its own height"},
    {51, 31_465} => {:unverified, "Communication Controls (Q6797)"},
    {51, 32_826} => {:unverified, "Chernabog's Last Charge (Q6900)"},
    {51, 33_063} => {:unverified, "Eldan Defense Laser (Q6986): 4.6 m, at the edge of the reach"},
    {51, 33_347} => {:unverified, "Datapad Interface (Q7027): a wall-mounted panel"},
    {51, 33_373} => {:unverified, "GOOP Cannon, quest giver (Q6975)"},
    {51, 50_747} =>
      {:needs_evidence,
       "Protostar Crash Victim, quest giver (Tremor Ridge): perhaps on the crashed ship of Q4525"},
    {51, 53_434} => {:by_design, "Thayd relic display (Q9093): Thayd stands on structures"},
    {51, 53_739} => {:by_design, "Thayd relic display (Q9136): Thayd stands on structures"},
    {51, 53_756} => {:by_design, "Thayd relic display (Q9137): Thayd stands on structures"},
    {51, 53_848} => {:by_design, "Thayd relic display (Q9147): Thayd stands on structures"},
    {51, 53_877} => {:by_design, "Thayd relic display: Thayd stands on structures"},
    {51, 63_228} => {:unverified, "Sinister Effigy (Q9588, Q9589)"},
    {426, 50_977} => {:unverified, "lone flower, quest giver (Q8962)"},
    {870, 24_482} => {:unverified, "Control Panel of Last Resistance (Q5594), Megatech Station"},
    {990, 28_080} => {:unverified, "Espernetic Interface (Q6302), Everstar Grove"},
    {1387, 26_135} =>
      {:proven,
       "Eldan Terminal (Q5868, objective 9205): players completed it (production reports 31, 32)"},
    {1387, 46_980} =>
      {:needs_evidence,
       "Shuttle Navigation zone exit console (Q5866): perhaps on a shuttle the capture lacks"}
  }

  # Report 22's player, where they stood beside the moved Camp Icefury controls.
  @icefury_reporter {4529.8, -700.2, -5194.5}
  @client_reach 5.0

  setup_all do
    {:ok, units: quest_units()}
  end

  test "no quest object of level 15 or below floats out of reach unless moved or documented", %{
    units: units
  } do
    floating = for u <- units, u.above > @reach, not u.moved, do: u

    undocumented =
      Enum.reject(floating, &Map.has_key?(@exceptions, {&1.world_id, &1.creature_id}))

    assert undocumented == [],
           "floating quest objects with no designed move or documented exception:\n" <>
             Enum.map_join(undocumented, "\n", fn u ->
               "  world #{u.world_id} creature #{u.creature_id} at #{inspect(u.position)}, " <>
                 "#{Float.round(u.above, 1)} m above the terrain"
             end)
  end

  test "every documented exception still names a floating quest object", %{units: units} do
    floating =
      for u <- units,
          u.above > @reach,
          not u.moved,
          into: MapSet.new(),
          do: {u.world_id, u.creature_id}

    stale = @exceptions |> Map.keys() |> Enum.reject(&MapSet.member?(floating, &1))
    assert stale == [], "exceptions with nothing floating left (remove them): #{inspect(stale)}"
  end

  test "each designed move names exactly one captured spawn" do
    for {world_id, moves} <- DesignedSpawns.moves(), m <- moves do
      {:ok, %{creature_spawns: creatures, object_spawns: objects}} =
        Store.get_creature_spawns(world_id)

      # CollectableUnit (type 8) is captured as an object but spawned as a quest unit.
      collectables = Enum.filter(objects, &(&1.entity_type == 8))

      matching =
        for s <- creatures ++ collectables,
            s.creature_id == m.creature_id,
            dist(Enum.map(s.position, &(&1 * 1.0)), m.from) <= 0.05,
            do: s

      assert length(matching) == 1,
             "move of creature #{m.creature_id} in world #{world_id} matches #{length(matching)} spawns"
    end
  end

  test "Camp Icefury keeps one set of ship controls, lowered to the terrain; the second was retired", %{
    units: units
  } do
    # The capture holds two control units; the owner asked for the duplicate panels to go
    # (retest 2026-11-30), so the second is retired and the first was lowered to the terrain under it.
    assert [only] =
             for(
               u <- units,
               u.world_id == 426,
               u.creature_id == 27_196,
               do: u
             )

    assert only.moved
    assert only.above < 1.0
  end

  # -- the quest objects ----------------------------------------------------------------------

  defp quest_units do
    levels = creature_levels()
    moves = DesignedSpawns.moves()

    for %{world_id: world_id, creature_spawns: spawns} <- Store.get_all_spawn_zones(),
        s <- spawns,
        Map.get(s, :entity_type) in @simple,
        (level = Map.get(levels, s.creature_id)) != nil,
        level <= @max_level,
        captured = Enum.map(s.position, &(&1 * 1.0)),
        [moved_def] <-
          [
            DesignedSpawns.apply_moves(
              [%{creature_id: s.creature_id, position: captured}],
              world_id,
              moves
            )
          ],
        [x, y, z] = moved_def.position,
        ground = Terrain.height_at(world_id, x, z),
        ground != nil do
      %{
        world_id: world_id,
        creature_id: s.creature_id,
        position: moved_def.position,
        moved: moved_def.position != captured,
        above: y - ground
      }
    end
  end

  # creature id => the lowest level of a quest it serves (objective target, giver, receiver).
  defp creature_levels do
    quests = Map.new(Store.list(:quests), &{&1[:ID] || &1[:id], &1})
    level = fn q -> Map.get(q, :conLevel, 99) end

    from_objectives =
      for q <- Map.values(quests),
          key <- [
            :objective0,
            :objective01,
            :objective02,
            :objective03,
            :objective04,
            :objective05
          ],
          (oid = Map.get(q, key, 0)) > 0,
          {:ok, o} <- [Store.get_quest_objective(oid)],
          o.type != @kill,
          cid <- objective_units(o),
          do: {cid, level.(q)}

    from_givers =
      for c <- Store.list(:creatures_full),
          prefix <- ["questIdGiven", "questIdReceive"],
          i <- 0..24,
          (qid = Map.get(c, String.to_atom(prefix <> String.pad_leading("#{i}", 2, "0")), 0)) not in [
            0,
            nil
          ],
          q = Map.get(quests, qid),
          q != nil,
          do: {c[:ID] || c[:id], level.(q)}

    Enum.reduce(from_objectives ++ from_givers, %{}, fn {cid, lv}, acc ->
      Map.update(acc, cid, lv, &min(&1, lv))
    end)
  end

  defp objective_units(o) do
    group =
      case Store.get_target_group(Map.get(o, :targetGroupIdRewardPane, 0)) do
        {:ok, %{type: @creature_list} = tg} ->
          for i <- 0..6, (id = Map.get(tg, String.to_atom("data#{i}"), 0)) > 0, do: id

        _ ->
          []
      end

    unit = if o.type == @activate_unit and Map.get(o, :data, 0) > 0, do: [o.data], else: []
    Enum.uniq(group ++ unit)
  end

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {p, q} -> (p - q) ** 2 end) |> Enum.sum() |> :math.sqrt()
end
