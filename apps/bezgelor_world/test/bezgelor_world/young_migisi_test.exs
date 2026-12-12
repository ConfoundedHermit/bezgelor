defmodule BezgelorWorld.YoungMigisiTest do
  @moduledoc """
  "Portside of Starboard" (5578, Whitevale): "Free Young Migisi in the Fortune's Fool" (8685, activate Creature2 25413
  "Q5578 - Young Migisi - Personal Spawn on Wooden Stake"). Reports 708 and 1703: "Free Young Migisi: he doesn't seem to
  exist", "young migisi does not show up for me to free them", both filed inside the wreck (WorldZone 1833) after the kill
  step 8354 (Redmoon First Mate Darguna 24100 and Blackbeak 24106).

  The client data: 8685's marker WorldLocation2 17980 is outside, at the hull door (8232 "Enter the Fortune's Fool through
  the hull door" has the same marker), 200 m above and 170 m away from the room inside. Its QuestDirection 214 points, for
  a player in WorldZone 1833, at WorldLocation2 17981 (radius 33), the room where the capture has Darguna, Blackbeak and the
  Wooden Stake (25412, "Wooden Stake - Whitevale - Tract 3 - Ep 3") that Migisi's row names. The designed spawn stood Migisi
  on the outside marker; the generator's correction (CORRECTED_PLACES) stands him on the captured stake.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.{DesignedSpawns, PropBindings}
  alias BezgelorWorld.Zone.Creatures

  @whitevale 51
  @migisi 25_413
  @stake [3966.749, -1191.766, -140.5911]
  # WorldLocation2 17981 (QuestDirection 214, entry for WorldZone 1833) and its radius.
  @room {[3972.1, -1194.6, -147.9], 33.3}
  # Where the player of report 1703 stood, in the room after the kills.
  @reporter_1703 [3978.8, -1195.0, -145.9]

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "reports 708, 1703: Young Migisi stands on the captured Wooden Stake in the room inside the wreck" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@whitevale)
    assert [migisi] = for(d <- defs, d.creature_id == @migisi, do: d)
    assert dist(migisi.position, @stake) < 0.05
    {center, radius} = @room
    assert dist(migisi.position, center) < radius
    assert dist(migisi.position, @reporter_1703) < 15.0
  end

  test "control: the stake and the captors stay, and every other designed spawn of the world is where the data puts it" do
    {:ok, defs, designed} = Creatures.world_spawn_defs(@whitevale)
    assert [stake] = for(d <- defs, d.creature_id == 25_412, do: d)
    assert dist(stake.position, @stake) < 0.01
    assert [_] = for(d <- defs, d.creature_id == 24_100, do: d)

    placed = MapSet.new(for d <- defs, is_list(d.position), do: {d.creature_id, d.position})
    # Other designed moves of the world (designed_spawn_moves.json) are their own tests' business.
    moves = Map.get(DesignedSpawns.moves(), @whitevale, [])

    # So are the units a prop binding moves onto its prop (prop_bindings.json, `move_to`).
    moves =
      moves ++
        for b <- Map.get(PropBindings.all(), @whitevale, []),
            b.move_to != nil,
            do: %{creature_id: b.creature_id, from: b.position}

    missing =
      for d <- designed,
          d.creature_id != @migisi,
          is_list(d.position),
          not Enum.any?(moves, &(&1.creature_id == d.creature_id and dist(&1.from, d.position) <= 0.05)),
          not MapSet.member?(placed, {d.creature_id, d.position}),
          do: {d.creature_id, d.position}

    assert missing == []
  end
end
