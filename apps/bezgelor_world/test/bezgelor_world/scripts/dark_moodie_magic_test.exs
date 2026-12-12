defmodule BezgelorWorld.Scripts.DarkMoodieMagicTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.DarkMoodieMagic

  @world 22
  @quest 5501
  @ordinary 23_775
  @final 23_790
  @marker {-5515.402832, -918.9, -1700.503418}
  @combat_edge {-5543.1934, -918.4547, -1686.6212}
  @outside {-5570.0, -918.9, -1700.503418}

  setup do
    id = 75_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 850_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, DarkMoodieMagic, nil}]
      )

    %{id: script_id} = script(zone, "DarkMoodieMagic")
    hold_timers(zone, script_id)

    %{id: id, zone: zone}
  end

  test "approaching the marker and killing the first skeleton do not finish the quest", %{
    id: id,
    zone: zone
  } do
    seed_quest(id)
    player = enter_player(zone, id, @outside)
    check(zone)
    assert skeletons(zone, @ordinary) == []

    Instance.player_moved(zone, player, @combat_edge, nil)
    check(zone)
    assert skeletons(zone, @ordinary) == []

    Instance.player_moved(zone, player, @marker, nil)
    check(zone)

    assert [%{entity: %{guid: first}}] = skeletons(zone, @ordinary)
    assert skeletons(zone, @final) == []
    assert %{state: 1, objectives: [0, 0]} = quest(id)

    # The wire client kited just past the start radius while fighting the first skeleton.
    Instance.player_moved(zone, player, @combat_edge, nil)
    check(zone)
    assert [%{entity: %{guid: ^first}}] = skeletons(zone, @ordinary)

    damage(zone, first, player, 1_000_000)
    assert eventually(fn -> length(skeletons(zone, @final)) == 1 end, 3_000)
    assert skeletons(zone, @ordinary) == []
    assert %{state: 1, objectives: [0, 0]} = quest(id)

    [%{entity: %{guid: final}}] = skeletons(zone, @final)
    damage(zone, final, player, 1_000_000)

    assert eventually(fn -> match?(%{state: 2, objectives: [1, 1]}, quest(id)) end, 3_000)

    check(zone)
    assert skeletons(zone, @ordinary) == []
    assert skeletons(zone, @final) == []
    assert script_errors(zone) == []
  end

  test "without an open quest the marker does not spawn skeletons", %{id: id, zone: zone} do
    enter_player(zone, id, @marker)
    check(zone)

    assert skeletons(zone, @ordinary) == []
    assert skeletons(zone, @final) == []
    assert quest(id) == nil
    assert script_errors(zone) == []
  end

  test "rechecking does not duplicate a live skeleton, and leaving lets the player retry", %{
    id: id,
    zone: zone
  } do
    seed_quest(id)
    player = enter_player(zone, id, @marker)
    check(zone)

    assert [%{entity: %{guid: first}}] = skeletons(zone, @ordinary)
    check(zone)
    assert [%{entity: %{guid: ^first}}] = skeletons(zone, @ordinary)

    Instance.player_moved(zone, player, @outside, nil)
    check(zone)
    assert skeletons(zone, @ordinary) == []

    Instance.player_moved(zone, player, @marker, nil)
    check(zone)
    assert [%{entity: %{guid: retry}}] = skeletons(zone, @ordinary)
    refute retry == first
    assert skeletons(zone, @final) == []
    assert %{state: 1, objectives: [0, 0]} = quest(id)
    assert script_errors(zone) == []
  end

  defp seed_quest(id) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})
  end

  defp enter_player(zone, id, position) do
    enter(zone, connection(),
      id: id,
      position: position,
      character: [faction_id: 166, class: 4, level: 8],
      health: 10_000,
      luck: false
    )
  end

  defp check(zone), do: trigger(zone, "DarkMoodieMagic", :on_timer, [:check, nil])
  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])

  defp skeletons(zone, creature_id) do
    zone
    |> creatures_of(creature_id, @marker, 35.0)
    |> Enum.reject(&(&1.ai.state == :dead))
  end
end
