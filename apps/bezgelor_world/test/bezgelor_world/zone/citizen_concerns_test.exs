defmodule BezgelorWorld.Zone.CitizenConcernsTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @quest 3751
  @crate 25_284
  @carry_spell 31_098

  test "the crate stays through delivery until the quest is successfully turned in" do
    id = 73_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 1, 1, 1, 1, 0],
      reset: nil
    })

    zone = start_zone(scripts: nil)
    guid = enter(zone, connection(), id: id, character: [level: 15, faction_id: 166, class: 4])

    {:ok, crate} = Instance.spawn_creature(zone, 1, {0.0, 0.0, 0.0})

    :ok =
      Instance.update_creature(zone, crate, fn creature ->
        %{creature | entity: %{creature.entity | creature_id: @crate, faction: 219}}
        |> Map.put(:spawn_def, %{entity_type: 10, faction1: 219, faction2: 219})
      end)

    Instance.activate_unit(zone, guid, crate, :cast, 1)
    assert eventually(fn -> cargo(zone, guid) != nil end, 5_000)
    assert %{cast_id: cast, remaining_ms: nil} = cargo(zone, guid)
    removal = <<cast::little-32, 1::little-32, guid::little-32>>

    Instance.quest_complete(zone, guid, @quest, 0, true)
    assert %{cast_id: ^cast} = cargo(zone, guid)
    assert %{state: 1} = stored_quest(id)

    # Objective 8617 is EnterArea (22), trigger 2900.
    Instance.quest_objective(zone, guid, 22, 2900)
    assert %{cast_id: ^cast} = cargo(zone, guid)
    assert %{state: 2} = stored_quest(id)

    Instance.quest_complete(zone, guid, @quest, 0, true)
    remaining_cargo = cargo(zone, guid)
    assert %{state: 3} = stored_quest(id)
    refute remaining_cargo, "the completed quest still has its indefinite cargo aura"
    assert_receive {:sent, :server_spell_buff_remove, ^removal, :ok}, 3_000
  end

  defp stored_quest(id), do: get_in(MemoryStore.dump(id), [:quests, @quest])

  defp cargo(zone, guid),
    do: Enum.find(Instance.spell_state(zone, guid).auras, &(&1.spell4_id == @carry_spell))
end
