defmodule BezgelorWorld.Quest.QuestAbilitiesTest do
  @moduledoc """
  Quest abilities (#92): SpellSuccess objectives put their spell on the quest
  tracker (ServerQuestSpellShortcut) and the quest ability key
  (ClientCastObjectiveAbility) casts it. Real client data: "Catch and Release"
  (6674: ActivateTargetGroup 10345, then SpellSuccess 10349 = Spell4 34448
  "Q6674 Releasing Critters") and "Information Extraction" (6660: four
  sequential SpellSuccess objectives).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorProtocol.Packets.World.{ClientCastObjectiveAbility, ServerQuestSpellShortcut}
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @character_id 4351

  defp info(log \\ QuestLog.new()),
    do: %{character: %{id: nil, level: 8, race: 1, class: 1, faction_id: 167}, quests: log}

  defp quest(id, objectives, state \\ 1), do: %{id: id, state: state, flags: 2, objectives: objectives, reset: nil}

  defp log_with(quests), do: QuestLog.new(quests)

  defp decode_shortcut(data) do
    {:ok, spell, r} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, reason, r} = PacketReader.read_bits(r, 3)
    {:ok, source, r} = PacketReader.read_uint32(r)
    {:ok, add, _} = PacketReader.read_bits(r, 1)
    %{spell4_id: spell, reason: reason, source_id: source, add: add == 1}
  end

  describe "Abilities.wanted/1" do
    test "an unfinished SpellSuccess objective of an Accepted quest" do
      # 6674: objective 10345 (activate, count 5) then 10349 (SpellSuccess, count 5).
      assert Abilities.wanted(log_with([quest(6674, [0, 0, 0])])) == MapSet.new([{34448, 10349}])
    end

    test "nothing once the objective is done, the quest is Achieved or not Accepted" do
      assert Abilities.wanted(log_with([quest(6674, [5, 5, 0])])) == MapSet.new()
      assert Abilities.wanted(log_with([quest(6674, [5, 5, 6], 2)])) == MapSet.new()
      assert Abilities.wanted(log_with([quest(6674, [0, 0, 0], 3)])) == MapSet.new()
    end

    test "sequential objectives (6660) show their spell when the ones before are done" do
      assert Abilities.wanted(log_with([quest(6660, [0, 0, 0, 0])])) == MapSet.new([{34463, 10369}])
      assert Abilities.wanted(log_with([quest(6660, [1, 0, 0, 0])])) == MapSet.new([{34470, 10370}])
    end

    test "allowed?/2 is true only for a wanted spell" do
      log = log_with([quest(6674, [0, 0, 0])])
      assert Abilities.allowed?(log, 34448)
      refute Abilities.allowed?(log, 34463)
    end
  end

  describe "PlayerQuests keeps the tracker in step with the log" do
    test "push adds the shortcut, completing the objective removes it" do
      {info, out} = PlayerQuests.push(info(), 6674)

      adds = for {:player, :server_quest_spell_shortcut, data} <- out, do: decode_shortcut(data)
      assert [%{spell4_id: 34448, reason: 2, source_id: 10349, add: true}] = adds

      # Nothing is sent twice.
      {_info, again} = PlayerQuests.objective(info, 23, 3605, 1)
      assert for({:player, :server_quest_spell_shortcut, _} <- again, do: 1) == []

      {info, _} = PlayerQuests.objective(info, 23, 3605, 5)
      assert PlayerQuests.quest_ability?(info, 34448)

      # The objective counts 5 casts; the shortcut goes with the last.
      {info, all} =
        Enum.reduce(1..5, {info, []}, fn _n, {info, acc} ->
          {info, out} = PlayerQuests.spell_succeeded(info, 34448, [])
          {info, acc ++ out}
        end)

      removes = for {:player, :server_quest_spell_shortcut, data} <- all, do: decode_shortcut(data)
      assert [%{spell4_id: 34448, source_id: 10349, add: false}] = removes
      refute PlayerQuests.quest_ability?(info, 34448)
    end

    test "abandoning the quest removes it" do
      {info, _} = PlayerQuests.push(info(), 6674)
      {_info, out} = PlayerQuests.abandon(info, 6674)
      removes = for {:player, :server_quest_spell_shortcut, data} <- out, do: decode_shortcut(data)
      assert [%{spell4_id: 34448, add: false}] = removes
    end
  end

  describe "packets" do
    test "ServerQuestSpellShortcut is accepted by the client's parser" do
      if ClientOracle.available?() do
        for add <- [true, false] do
          packet = %ServerQuestSpellShortcut{spell4_id: 34448, reason: 2, source_id: 10349, add: add}
          assert :ok = ClientOracle.accepts?(ServerQuestSpellShortcut.opcode(), ClientOracle.encode(ServerQuestSpellShortcut, packet))
        end
      end
    end

    test "ClientCastObjectiveAbility reads the Spell4 id and target" do
      alias BezgelorProtocol.PacketWriter

      w =
        PacketWriter.new()
        |> PacketWriter.write_uint32(9)
        |> PacketWriter.write_bits(34448, 18)
        |> PacketWriter.write_uint32(77)
        |> PacketWriter.write_float32(1.5)
        |> PacketWriter.write_float32(-2.0)
        |> PacketWriter.write_float32(300.25)

      assert {:ok,
              %ClientCastObjectiveAbility{client_cast_id: 9, spell4_id: 34448, target_unit_id: 77, position: {1.5, -2.0, 300.25}},
              _} = ClientCastObjectiveAbility.read(PacketReader.new(PacketWriter.to_binary(w)))
    end

    # The 23 bytes the client's pack function (0x140093f80) writes for client cast id 9, Spell4
    # 34610, no target and the ground point (100.5, -20.25, 4000.75) (`oracle.py --pack`; the
    # oracle test in apps/bezgelor_protocol/test/client_oracle/client_cast_packets_test.exs).
    test "ClientCastObjectiveAbility reads the client's own bytes, ground point included" do
      payload = Base.decode16!("090000003287000000000000240B010088060330E81501")

      assert {:ok,
              %ClientCastObjectiveAbility{client_cast_id: 9, spell4_id: 34_610, target_unit_id: 0, position: {100.5, -20.25, 4000.75}},
              _} = ClientCastObjectiveAbility.read(PacketReader.new(payload))
    end
  end

  describe "in a zone" do
    setup do
      world_id = 950_000 + System.unique_integer([:positive])
      {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
      MemoryStore.reset(@character_id)

      on_exit(fn ->
        InstanceSupervisor.stop_instance(world_id, 1)
        MemoryStore.reset(@character_id)
      end)

      {:ok, zone: {world_id, 1}}
    end

    defp fake_connection do
      test = self()

      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          end

          loop.(loop)
        end

        loop.(loop)
      end)
    end

    defp enter(zone) do
      player = %Entity{
        guid: EntityId.player(@character_id),
        type: :player,
        name: "Tester",
        level: 8,
        position: {100.0, 0.0, 100.0},
        rotation: {0.0, 0.0, 0.0},
        health: 600,
        max_health: 600
      }

      # The real character is an Ecto struct (no Access): the zone must not index into it.
      character = %BezgelorDb.Schema.Character{id: @character_id, name: "Tester", class: 1, race: 1, level: 8, total_xp: 9000, faction_id: 167}
      :ok = Instance.enter(zone, player, character, fake_connection())
      EntityId.player(@character_id)
    end

    test "ClientCastObjectiveAbility casts the quest spell and credits the objective", %{zone: zone} do
      MemoryStore.save_quest(@character_id, quest(6674, [5, 0, 0]))
      guid = enter(zone)
      :ok = Instance.zone_entered(zone, guid, 2517)
      assert {:ok, %Entity{zone_id: 2517}} = Instance.get_entity(zone, guid)

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: 34448,
        target_id: 0,
        client_cast_id: 5
      })

      assert_receive {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>}

      # 2 s cast, then the objective moves.
      assert_receive {:sent, :server_spell_go, <<^cast_id::little-32, _::binary>>}, 6_000
      assert_receive {:sent, :server_quest_objective_update, data}, 6_000
      if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(:server_quest_objective_update, data))
      {:ok, 6674, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, 1, r} = PacketReader.read_uint32(r)
      assert {:ok, 1, _} = PacketReader.read_uint32(r)
    end

    test "the objective spell is refused outside its allowed subzones", %{zone: zone} do
      MemoryStore.save_quest(@character_id, quest(6674, [5, 0, 0]))
      guid = enter(zone)

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: 34448,
        target_id: 0,
        client_cast_id: 5
      })

      assert_receive {:sent, :server_spell_cast_result, data}
      {:ok, 5, reader} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, 34448, reader} = PacketReader.read_bits(reader, 18)
      assert {:ok, 0x97, _} = PacketReader.read_bits(reader, 9)
      refute_receive {:sent, :server_spell_start, _}
      refute_receive {:sent, :server_quest_objective_update, _}
      assert get_in(MemoryStore.dump(@character_id), [:quests, 6674, :objectives]) == [5, 0, 0]
    end

    test "a spell no objective calls for is refused", %{zone: zone} do
      MemoryStore.save_quest(@character_id, quest(6674, [5, 0, 0]))
      guid = enter(zone)

      Instance.cast_objective_ability(zone, guid, %{spell4_id: 34463, target_id: 0, client_cast_id: 5})
      refute_receive {:sent, :server_spell_start, _}, 500
      refute_receive {:sent, :server_quest_objective_update, _}, 200
    end
  end
end
