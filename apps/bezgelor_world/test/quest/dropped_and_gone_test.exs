defmodule BezgelorWorld.Quest.DroppedAndGoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase

  alias BezgelorData.Store
  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Sweep.Semantics
  alias BezgelorWorld.Zone.{Creatures, Instance, PlayerQuests}

  @quest 6776
  @world 22
  @stolen_data 32_206
  @reported_position {-2512.1, -938.7, -526.4}
  @outside {-2542.1, -938.7, -526.4}

  test "movement at the reported position locates the leader but does not recover the data" do
    info = %{character: %{id: nil, level: 23}, quests: QuestLog.new([accepted([0, 0])])}
    {info, _out} = PlayerQuests.moved(info, @world, @outside)
    assert %{state: 1, objectives: [0, 0]} = info.quests.quests[@quest]

    {info, _out} = PlayerQuests.moved(info, @world, @reported_position)
    assert %{state: 1, objectives: [1, 0]} = info.quests.quests[@quest]
  end

  test "the captured prop recovers the data only after its activation cast succeeds" do
    id = 72_000 + System.unique_integer([:positive])
    MemoryStore.save_quest(id, accepted([1, 0]))
    on_exit(fn -> MemoryStore.reset(id) end)

    # Use the exact captured prop without loading all of Auroria.
    assert {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(@world)
    [spawn] = Enum.filter(spawns, &(&1.creature_id == @stolen_data))
    {world, instance} = zone = start_zone()

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      {{:ok, _}, creatures} = Creatures.spawn_dynamic(state.zone_creatures, spawn)
      %{state | zone_creatures: creatures}
    end)

    [data] = creatures_of(zone, @stolen_data, @reported_position, 5.0)

    guid =
      enter(zone, connection(),
        id: id,
        position: @reported_position,
        character: [level: 23, faction_id: 166]
      )

    Instance.activate_unit(zone, guid, data.entity.guid, :plain)
    _ = Instance.info(zone)
    assert %{state: 1, objectives: [1, 0]} = quest(id)

    Instance.activate_unit(zone, guid, data.entity.guid, :cast)
    assert eventually(fn -> match?(%{state: 2, objectives: [1, 1]}, quest(id)) end, 5_000)
  end

  test "the levelling bot and the objective audit find the activation named by the client row" do
    assert {:ok,
            %{questAnimStateId: @quest, questAnimObjectiveIndex: 1, spell4IdActivate00: 1817}} =
             Store.get_creature_full(@stolen_data)

    assert {:ok, %{objectives: [_, %{id: 10_588, locations: [24_174]} = recover]}} =
             Info.get(@quest)

    assert Knowledge.plan(recover) == {:activate, [@stolen_data]}
    assert Semantics.route(recover, %{members: %{}, effects: MapSet.new(), events: %{}}) == :event
  end

  defp accepted(objectives),
    do: %{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])
end
