defmodule BezgelorWorld.TechnicianNanciTest do
  @moduledoc """
  "Calling the Arkship" (4926, Galeras): "Speak with Technician Nanci behind the Chronicle House" (6960, TalkTo Creature2
  18761 "Technician Nanci - Personal"). Reports 1004 and 1818: "the Quest NPC you need to talk to is not reachable, he is
  inside of a Rock"; the player of 1818 stood 3 m above her, on what she is inside.

  The capture has Nanci's other version, 18617 "Technician Nanci - Objective", at (5245.442, -882.459, -2349.449), 0.06 m
  from the objective's marker WorldLocation2 13559: where retail stood her. 18617 is shown only while the quest is not taken
  (prerequisiteIdVisibility 6524: QuestState 4926 Equal 0, or 4). 18761, the one the step names, was never captured; the
  designed spawn put her on the marker but 3 m to the side (the generator keeps 1 m between any two spawns), into the rock.
  The generator's correction (CORRECTED_PLACES) stands her where the capture saw Nanci.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.{DesignedSpawns, PropBindings}
  alias BezgelorWorld.Zone.Creatures

  @galeras 51
  @nanci_personal 18_761
  @nanci_captured [5245.442, -882.4587, -2349.449]
  # Where the player of report 1004 stood, at the marker's height.
  @reporter_1004 [5243.9, -882.8, -2348.0]

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "reports 1004, 1818: the Nanci the step names stands where the capture saw Technician Nanci" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@galeras)
    assert [nanci] = for(d <- defs, d.creature_id == @nanci_personal, do: d)
    assert dist(nanci.position, @nanci_captured) < 0.05
    assert dist(nanci.position, @reporter_1004) < 2.5
  end

  test "control: the captured Nanci stays, and every other designed spawn of Galeras is where the designed data puts it" do
    {:ok, defs, designed} = Creatures.world_spawn_defs(@galeras)
    assert [captured] = for(d <- defs, d.creature_id == 18_617, do: d)
    assert dist(captured.position, @nanci_captured) < 0.01

    placed = MapSet.new(for d <- defs, is_list(d.position), do: {d.creature_id, d.position})
    # Other designed moves of Galeras (designed_spawn_moves.json) are their own tests' business.
    moves = Map.get(DesignedSpawns.moves(), @galeras, [])

    # So are the units a prop binding moves onto its prop (prop_bindings.json, `move_to`).
    moves =
      moves ++
        for b <- Map.get(PropBindings.all(), @galeras, []),
            b.move_to != nil,
            do: %{creature_id: b.creature_id, from: b.position}

    missing =
      for d <- designed,
          d.creature_id != @nanci_personal,
          is_list(d.position),
          not Enum.any?(moves, &(&1.creature_id == d.creature_id and dist(&1.from, d.position) <= 0.05)),
          not MapSet.member?(placed, {d.creature_id, d.position}),
          do: {d.creature_id, d.position}

    assert missing == []
  end
end
