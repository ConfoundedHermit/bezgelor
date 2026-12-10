defmodule BezgelorWorld.Quest.QuestNpcPlacementTest do
  @moduledoc """
  Report 35 (bez-af5) asked where Lucy Lazarin was; this asks it of every levels 1-15 quest
  (`Sweep.Scope.quests/0`): does each NPC the player must meet have a spawn the server makes
  (captured, designed or an object the zone spawns; `Sweep.Scope.places/1`) where the quest
  needs it?

    * a giver: somewhere, and inside the zone the quest's accept prerequisite names when it
      names one (InSubZone, type 26 Equal; bezgelor-qzc);
    * a receiver (not for a quest handed in over the communicator): in view of the quest's
      receiver location (Quest2 WorldLocation2IdReceiver or an alternate receiver's
      location, the map's "1") when that lies in a world with spawns, else somewhere;
    * a TalkTo (3) or TalkToTargetGroup (18) target: in view of one of the objective's
      markers (QuestObjective worldLocationsIdIndicator) when it has one in a world with
      spawns, else somewhere.

  "In view" is the 200 m within which the server sends a player its units
  (`BezgelorProtocol.CreatureView`), plus the marker's radius (at most 100 m).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, Relations}
  alias BezgelorWorld.Sweep.Scope

  @near 200.0
  @in_sub_zone 26
  @equal 1
  @talk_to 3
  @talk_to_target_group 18
  # The 30 the audit finds (2026-10-22) that no rule of `tools/designed_spawns/generate.py`
  # places; every one is in its `unplaced` list or in an instance's own data. A new gap fails.
  @known MapSet.new(
           # Givers with no spawn and no source row to place them by (generate.py: "no quest it
           # follows with a receiver location, not its own receiver, no objective marker"):
           # communicator-call and "NoSpawn" givers, the Mechari/Chua/Draken intro givers, the
           # relic figurines, Crimson Isle's Air Drop Crate, Octane.
           # Givers with no place inside the zone the accept prerequisite names (bezgelor-qzc's
           # "no place inside zone Z").
           # Receivers with no spawn and no receiver location (8117, 9203).
           # The Exile arkship's Docking Bay copies of Durek and Lazarin (47749, 47750): not in
           # the arkship's instance data.
           # Placed since by where Jabbithole's users saw them (jabbithole_positions.json): 3506, 5548,
           # 9130, 9134, 9147.
           # 9144 (1.1.6, fix/rpt-museum): the Dominion twin of 9145. Its giver, Farside's Primal Matrix
           # Stabilizer (53833), had no spawn on 1.1.5 either ("unplaced" in designed_spawns.json); the
           # quest is in scope since its receiver Artemis Zin also stands in the museum (WorldZone 4380,
           # under Illium). On 1.1.5 her only places were the generator's guesses with no zone (area 0).
           [{5766, :giver}, {5822, :giver}, {8117, :giver}] ++
             [
               {9131, :giver},
               {9132, :giver},
               {9133, :giver},
               {9135, :giver}
             ] ++
             [{9144, :giver}, {9145, :giver}, {9203, :giver}, {10610, :giver}, {10612, :giver}] ++
             [
               {4969, :giver},
               {5504, :giver},
               {5505, :giver},
               {5506, :giver},
               {5507, :giver},
               {6438, :giver}
             ] ++
             [{8117, :receiver}, {9203, :receiver}] ++
             [{6759, :talk_to}, {6762, :talk_to}]
         )

  @alt_receivers [
    :worldLocation2IdAltReceiver00,
    :worldLocation2IdAltReceiver01,
    :worldLocation2IdAltReceiver02
  ]

  test "every levels 1-15 quest's giver, receiver and talk target stands where the quest needs it" do
    Relations.warm()
    quests = Scope.quests()
    assert length(quests) > 500, "the quest tables are not loaded"

    gaps = Enum.flat_map(quests, &gaps/1)

    report =
      gaps
      |> Enum.map(fn {quest, role, ids, why} -> "  #{quest} #{role} #{inspect(ids)}: #{why}" end)
      |> Enum.join("\n")

    counts = gaps |> Enum.frequencies_by(&elem(&1, 1)) |> Enum.sort()

    IO.puts(
      "\n[placement audit] #{length(quests)} quests, #{length(gaps)} gaps #{inspect(counts)}"
    )

    found = MapSet.new(gaps, fn {quest, role, _ids, _why} -> {quest, role} end)
    new = MapSet.difference(found, @known)

    assert MapSet.size(new) == 0,
           "quest NPCs that stand nowhere the quest needs them: #{inspect(MapSet.to_list(new))}\n#{report}"

    gone = MapSet.difference(@known, found)

    assert MapSet.size(gone) == 0,
           "placed now, drop them from @known: #{inspect(MapSet.to_list(gone))}"
  end

  test "report 35: Lucy Lazarin stands at Nature's Uprising's receiver location" do
    assert [] = gaps(Enum.find(Scope.quests(), &(&1.id == 6296)))
  end

  # 1.1.6's museum (fix/rpt-museum) adds a place for the relic quests' receiver and takes none away:
  # Artemis Zin (53616) keeps the two spots 1.1.5 spawned her at (designed_spawns.json, the
  # generator's guesses) and gains the museum's hand-in (WorldLocation2 42141, WorldZone 4380).
  test "the relic quests' receiver keeps every place 1.1.5 gave her and stands in the museum too" do
    Relations.warm()
    places = Scope.places(53_616)

    for {world, at} <- [{22, {-2222.83, -728.15, -2994.15}}, {51, {3461.417, -897.261, -985.541}}] do
      assert Enum.any?(places, &(&1.world == world and distance(&1.position, at) < 0.01)),
             "Artemis Zin lost her 1.1.5 spawn in world #{world} at #{inspect(at)}: #{inspect(places)}"
    end

    assert Enum.any?(places, &(&1.world == 22 and &1.area_id == 4380)),
           "Artemis Zin does not stand in the museum (WorldZone 4380): #{inspect(places)}"

    assert %{zone: "illium"} = Enum.find(Scope.quests(), &(&1.id == 9144))
    assert Relations.receivers(9144) == [53_616]
  end

  test "Renzo's journal stays in Northern Wilds and his wife's hand-in stays in Thayd" do
    Relations.warm()

    assert Enum.any?(Scope.places(37_237), &(&1.world == 426 and &1.area_id == 597))
    assert 53_909 in Relations.receivers(9153)
    assert Enum.any?(Scope.places(53_909), &(&1.world == 51 and &1.area_id == 2546))
    refute Enum.any?(Scope.places(53_909), &(&1.world == 426))
  end

  defp gaps(%{id: id, info: info}) do
    givers = Enum.filter(Relations.givers(id), &creature?/1)
    receivers = Enum.filter(Relations.receivers(id), &creature?/1)

    giver_gaps(id, info, givers) ++ receiver_gaps(id, info, receivers) ++ talk_gaps(id, info)
  end

  defp giver_gaps(_id, _info, []), do: []

  defp giver_gaps(id, info, givers) do
    places = Enum.flat_map(givers, &Scope.places/1)

    cond do
      places == [] ->
        [{id, :giver, givers, "no spawn"}]

      true ->
        for zone <- prerequisite_zones(info),
            not Enum.any?(places, &inside?(&1.area_id, zone)),
            do:
              {id, :giver, givers,
               "no spawn inside WorldZone #{zone}, which the accept prerequisite names"}
    end
  end

  defp receiver_gaps(_id, _info, []), do: []

  defp receiver_gaps(id, info, receivers) do
    if Info.communicator_received?(info) do
      []
    else
      places = Enum.flat_map(receivers, &Scope.places/1)

      locations =
        [
          Info.field(info, :WorldLocation2IdReceiver)
          | Enum.map(@alt_receivers, &Info.field(info, &1))
        ]
        # A Widow's Closure reuses Final Farewell's marker at Renzo's corpse, not its Thayd hand-in.
        |> Enum.reject(&(id == 9153 and &1 == 40_430))
        |> locations()

      cond do
        places == [] ->
          [{id, :receiver, receivers, "no spawn"}]

        locations == [] or near_any?(places, locations) ->
          []

        true ->
          [
            {id, :receiver, receivers,
             "none within #{@near} m of the receiver location #{inspect(Enum.map(locations, & &1.id))}"}
          ]
      end
    end
  end

  defp talk_gaps(id, info) do
    for o <- info.objectives,
        o.type in [@talk_to, @talk_to_target_group],
        ids = talk_targets(o),
        ids != [],
        gap = talk_gap(o, ids),
        gap != nil,
        do: {id, :talk_to, ids, "objective #{o.id}: #{gap}"}
  end

  defp talk_gap(o, ids) do
    places = Enum.flat_map(ids, &Scope.places/1)
    markers = locations(Map.get(o, :locations, []))

    cond do
      places == [] -> "no spawn"
      markers == [] or near_any?(places, markers) -> nil
      true -> "none within #{@near} m of a marker #{inspect(Enum.map(markers, & &1.id))}"
    end
  end

  defp talk_targets(%{type: @talk_to, data: data}) when data > 0, do: [data]

  defp talk_targets(%{type: @talk_to_target_group, data: data}),
    do: BezgelorData.Paths.target_group_creatures(data)

  defp talk_targets(_), do: []

  # WorldLocation2 rows in worlds the server spawns.
  defp locations(ids) do
    worlds = MapSet.new(Scope.worlds())

    for id <- ids,
        is_integer(id) and id > 0,
        {:ok, l} <- [Store.get_world_location(id)],
        MapSet.member?(worlds, l.worldId),
        do: %{
          id: id,
          world: l.worldId,
          position: {l.position0, l.position1, l.position2},
          radius: Map.get(l, :radius, 0) || 0
        }
  end

  defp near_any?(places, locations) do
    Enum.any?(places, fn p ->
      Enum.any?(locations, fn l ->
        p.world == l.world and distance(p.position, l.position) <= @near + min(l.radius, 100)
      end)
    end)
  end

  defp prerequisite_zones(info) do
    case Store.get_prerequisite(Info.field(info, :prerequisiteId)) do
      {:ok, p} ->
        for i <- 0..2,
            Map.get(p, :"prerequisiteTypeId#{i}") == @in_sub_zone,
            Map.get(p, :"prerequisiteComparisonId#{i}") == @equal,
            zone = Map.get(p, :"value#{i}"),
            is_integer(zone) and zone > 0,
            uniq: true,
            do: zone

      _ ->
        []
    end
  end

  defp inside?(area, zone), do: inside?(area, zone, 0)
  defp inside?(_area, _zone, depth) when depth > 12, do: false
  defp inside?(area, _zone, _depth) when area in [nil, 0], do: false
  defp inside?(zone, zone, _depth), do: true

  defp inside?(area, zone, depth) do
    case Store.get(:zones, area) do
      {:ok, %{parent_zone_id: parent}} -> inside?(parent, zone, depth + 1)
      _ -> false
    end
  end

  defp creature?(id), do: match?({:ok, _}, Store.get_creature_full(id))

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
