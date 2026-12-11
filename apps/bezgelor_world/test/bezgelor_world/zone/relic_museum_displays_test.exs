defmodule BezgelorWorld.Zone.RelicMuseumDisplaysTest do
  @moduledoc """
  Issue #1544: "Loftite Crystal Skull does not appear on the museum pedestal". Quest 9136 (Thayd, The Blue
  Horizon Museum, world 51): the pedestal Creature2 53739 ("Relic Quest Obj Q9136") is captured on the museum
  floor at WorldLocation2 42271, and the turn-in leaves nothing standing there, because the displayed skull
  Creature2 53740 ("Relic Quest End Q9136") is never spawned. Each "Relic Quest End" unit has a
  `prerequisiteIdVisibility` gate (quest state), which the server applies to designed spawns
  (`BezgelorWorld.Zone.VisibilityGates.index/1` over the zone's creatures). The generator places it at its
  pedestal, behind the switch `museum_displays`.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Zone.VisibilityGates

  # The Loftite Crystal Skull pedestal, captured at the objective's marker 42271 (creature_spawns.json, world 51).
  @skull_pedestal {4253.442, -664.388, -1661.673}
  # The Illium Tech-Tome pedestal (53610, #964), which the end unit 53612 stands on.
  @tech_tome_pedestal {-3372.154, -1033.205, -1673.113}

  defp at?(spawn, {x, y, z}) do
    {sx, sy, sz} = List.to_tuple(spawn.position)
    :math.sqrt(:math.pow(sx - x, 2) + :math.pow(sy - y, 2) + :math.pow(sz - z, 2)) < 0.05
  end

  defp displays(world, creature_id),
    do: Enum.filter(DesignedSpawns.for_world(world), &(&1.creature_id == creature_id))

  setup do
    on_exit(fn -> Application.delete_env(:bezgelor_world, :museum_displays) end)
    :ok
  end

  test "the Loftite Crystal Skull display (53740) stands on its pedestal in the Blue Horizon Museum (#1544)" do
    assert [skull] = displays(51, 53_740)
    assert at?(skull, @skull_pedestal)
    assert skull.quest_id == 9136
    assert skull.switch == :museum_displays

    # The spawn definition carries the entry's basis as its label; the in-place reading is a guess.
    assert skull.label =~ "unconfirmed"
    assert skull.label =~ ~r/: guess$/

    # The gate that shows it once the quest is turned in (the server applies it to designed spawns).
    assert VisibilityGates.gate(53_740) == 23_854
  end

  test "the Illium Tech-Tome display (53612) stands on its pedestal (#964)" do
    assert [tech] = displays(22, 53_612)
    assert at?(tech, @tech_tome_pedestal)
    assert tech.quest_id == 9092
  end

  test "the switch museum_displays: false takes the relic displays out and leaves the pedestals" do
    Application.put_env(:bezgelor_world, :museum_displays, false)

    assert displays(51, 53_740) == []
    assert displays(22, 53_612) == []
    assert VisibilityGates.gate(53_739) == nil
    assert VisibilityGates.gate(53_756) == nil

    # The pedestals stay: they are the Illium fix's placements and are not under this switch.
    assert [_ | _] = displays(51, 53_739) ++ displays(22, 53_610)
  end
end
