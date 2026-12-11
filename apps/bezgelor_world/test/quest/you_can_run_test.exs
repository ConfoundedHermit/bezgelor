defmodule BezgelorWorld.Quest.YouCanRunTest do
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Handler.{NpcHandler, QuestHandler}
  alias BezgelorWorld.Quest.{Abilities, ClientActivation, MemoryStore, ObjectiveRules, QuestLog}

  @quest 5257
  @glue_step 7722
  @glue 29_062
  @ric 21_646
  @ric_at {4815.83, -940.9833, -828.0681}
  @reported_at {4814.4, -941.8, -832.3}

  test "world entry offers Gambler's Glue only once the talk step has been done" do
    refute ClientActivation.dialog?(@ric, %{@quest => {1, [1, 0]}})
    assert ClientActivation.interact(@ric, %{@quest => {1, [1, 0]}}) == []
    refute ObjectiveRules.spell_less?(@ric)
    assert Abilities.entry_packets(QuestLog.new([quest([0, 0])])) == []

    assert [{:server_quest_spell_shortcut, data}] =
             Abilities.entry_packets(QuestLog.new([quest([1, 0])]))

    assert_shortcut(data, 1)
  end

  test "talking to Ric unlocks the glue, which credits only within range and leaves Ric visible" do
    id = 82_000 + System.unique_integer([:positive])
    MemoryStore.save_quest(id, quest([0, 0]))
    on_exit(fn -> MemoryStore.reset(id) end)

    {world, instance} = zone = start_zone()
    ric = spawn_creature(world, @ric_at, creature_id: @ric, faction: 219, level: 24)

    guid =
      enter(zone, connection(), id: id, position: @reported_at, character: [level: 22, class: 3])

    state = %{session_data: %{world_id: world, instance_id: instance, entity_guid: guid}}

    assert {:ok, ^state} = NpcHandler.handle(Wire.interact(ric), state)
    await_packet(:server_quest_objective_update)
    assert %{state: 1, objectives: [1, 0]} = MemoryStore.dump(id).quests[@quest]
    assert_shortcut(await_packet(:server_quest_spell_shortcut), 1)

    {x, y, z} = @ric_at
    Instance.player_moved(zone, guid, {x + 33.0, y, z}, nil)
    cast(state, 7, ric)

    {:ok, 7, reader} =
      PacketReader.read_uint32(PacketReader.new(await_packet(:server_spell_cast_result)))

    {:ok, @glue, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, 0x11, _} = PacketReader.read_bits(reader, 9)
    assert %{state: 1, objectives: [1, 0]} = MemoryStore.dump(id).quests[@quest]

    Instance.player_moved(zone, guid, @reported_at, nil)
    cast(state, 8, ric)
    assert_shortcut(await_packet(:server_quest_spell_shortcut), 0)
    assert %{state: 2, objectives: [1, 1]} = MemoryStore.dump(id).quests[@quest]
    refute_receive {:connection_message, {:hide_creature, ^ric}}
  end

  defp quest(objectives),
    do: %{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}

  defp cast(state, cast_id, ric) do
    payload = Wire.cast_objective_ability(cast_id, @glue, ric, @ric_at)
    assert {:ok, ^state} = QuestHandler.CastObjectiveAbility.handle(payload, state)
  end

  defp assert_shortcut(data, add) do
    {:ok, @glue, reader} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, 2, reader} = PacketReader.read_bits(reader, 3)
    {:ok, @glue_step, reader} = PacketReader.read_uint32(reader)
    assert {:ok, ^add, _} = PacketReader.read_bits(reader, 1)
  end
end
