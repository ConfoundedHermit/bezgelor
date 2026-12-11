defmodule BezgelorWorld.Quest.MeetingInDarknessTest do
  @moduledoc """
  Reports 1665, 1476, 1790, 1804, 1833: "A Meeting in Darkness" (5925), "Survive Apprentice Laveka's
  demonstration" (QuestObjective 12905, sequential after the holdout 8924). The step's marker (QuestDirection
  2301) is the totem 33624, where the holdout starts, but its unit is Laveka 25491, 216 m away; the server
  completed the step only by coming up to her, so players who stood at the totem waited for nothing.
  Standing at the totem now counts while that step is the open one (designed, docs/design/designed-values.md,
  Quests; switch `laveka_totem_stand_in`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @quest 5925
  # The totem 33624 (world 22) and a spot 15 m away, out of its reach.
  @totem {-5346.0, -940.5, 19.4}
  @outside {-5346.0, -940.5, 34.4}
  # Apprentice Laveka 25491 (world 22).
  @laveka {-5171.3, -935.7, -108.2}

  setup do
    id = 75_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 22, instance_id: 859_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "standing at the totem completes the demonstration once the holdout is done", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [1, 1, 1, 0])
    Instance.player_moved(zone, guid, @totem, nil)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 1] end, 3_000), inspect(objectives(id))
  end

  test "one successful totem activation completes the demonstration while standing still", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [1, 0, 0, 0])
    Instance.player_moved(zone, guid, @totem, nil)

    totem =
      zone
      |> Instance.creatures_in_range(@totem, 2.0)
      |> Enum.find(&(&1.entity.creature_id == 33_624))

    assert totem
    assert objectives(id) == [1, 0, 0, 0]
    Instance.activate_unit(zone, guid, totem.entity.guid, :cast, 1)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 1] end, 5_000), inspect(objectives(id))
  end

  # The holdout (8924, CompleteEvent 333) has no event of ours, so being at the totem stands in for it (a
  # designed rule since #95): a player who arrives before it is done gets the holdout first, then the step.
  test "arriving at the totem with the holdout open does the holdout and then the demonstration",
       %{
         id: id,
         zone: zone
       } do
    guid = at(zone, id, [1, 1, 0, 0])
    Instance.player_moved(zone, guid, @totem, nil)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 1] end, 3_000), inspect(objectives(id))
  end

  # The way that worked before (six completions): coming up to Laveka herself, 216 m from the totem. The totem
  # rule must not take it away (a designed credit unit marks a step as "another rule completes it", which
  # switches the approach rule off for that step).
  test "coming up to Laveka still completes it", %{id: id, zone: zone} do
    {x, y, z} = @laveka
    away = {x, y, z + 15.0}

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 1, 1, 0],
      reset: nil
    })

    guid = enter(zone, connection(), id: id, position: away, character: [level: 12])
    Instance.player_moved(zone, guid, away, nil)
    Instance.player_moved(zone, guid, @laveka, nil)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 1] end, 3_000), inspect(objectives(id))
  end

  test "the switch takes it out", %{id: id, zone: zone} do
    Application.put_env(:bezgelor_world, :laveka_totem_stand_in, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :laveka_totem_stand_in) end)
    guid = at(zone, id, [1, 1, 1, 0])
    Instance.player_moved(zone, guid, @totem, nil)
    Process.sleep(1_000)
    assert objectives(id) == [1, 1, 1, 0]
  end

  defp at(zone, id, progress) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil})

    guid = enter(zone, connection(), id: id, position: @outside, character: [level: 12])
    Instance.player_moved(zone, guid, @outside, nil)
    guid
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
