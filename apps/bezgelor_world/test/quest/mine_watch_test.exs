defmodule BezgelorWorld.Quest.MineWatchTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Test.SpellPacketDecode

  @world 51
  @quest 4762
  @objective 7116
  @tank 19_387
  @cliffs {4664.0, -811.8, -2649.9}
  @script "Escorts"

  test "a bystander sees only the tank walking the mine watch route" do
    id = 73_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 830_000 + System.unique_integer([:positive]),
        scripts: [{:map, [@world], BezgelorWorld.Scripts.Escorts, %{world_id: @world}}]
      )

    %{id: script_id} = script(zone, @script)
    hold_timers(zone, script_id, 0)

    spectator = enter(zone, connection(), position: @cliffs)

    # The watcher has planted all five mines and taken cover. The bystander has not.
    :ok =
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 0,
        objectives: [5, 1, 0],
        reset: nil
      })

    watcher = enter(zone, connection(), id: id, position: @cliffs)
    trigger(zone, @script, :on_timer, [:tick, nil])

    key = {watcher, @objective}
    %{runs: %{^key => %{tag: tag}}} = script_state(zone, @script)
    assert_action(zone, {:move_to, {:spawned, ^tag}, _, _})

    assert [tank] = visible_tanks(zone, watcher)
    assert visible_tanks(zone, spectator) == [tank]

    {:ok, route} = Escorts.route(@objective)

    for leg <- 1..(length(route.points) - 1) do
      trigger(zone, @script, :on_timer, [{:leg, key, leg}, nil])
    end

    assert get_in(MemoryStore.dump(id), [:quests, @quest, :objectives]) == [5, 1, 1]
    assert visible_tanks(zone, spectator) == [tank]
    trigger(zone, @script, :on_timer, [{:park, key}, nil])
    assert visible_tanks(zone, spectator) == []
  end

  defp visible_tanks({@world, instance_id}, viewer) do
    {packets, session} =
      CreatureView.enter_world(%{entity_guid: viewer, instance_id: instance_id}, @world, @cliffs)

    CreatureView.clear(session)

    for {:server_entity_create, payload} <- packets,
        %{creature_id: @tank, guid: guid} <- [SpellPacketDecode.entity_create(payload)],
        do: guid
  end
end
