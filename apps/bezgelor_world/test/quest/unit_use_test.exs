defmodule BezgelorWorld.Quest.UnitUseTest do
  @moduledoc """
  Using a quest unit (docs/research/2026-10-16-unit-activation.md): the activation counts
  when the unit's activate spell succeeds on it, a unit advances an objective once per
  player (for every objective type, kept with the quest), and a unit that has served all it
  can is hidden from the player for good (the connection's hidden set).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{Connection, CreatureView, PacketReader}
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Quest.{DbStore, Info, MemoryStore, QuestLog, Relations}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @character_id 4343
  @pos {4125.596, -686.9635, -5246.481}

  setup do
    world_id = 950_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: {world_id, 1}, w: world_id}
  end

  defp at(n), do: {elem(@pos, 0) + n * 1.0, elem(@pos, 1), elem(@pos, 2)}

  defp spawn_creature(w, creature_id, position, overrides \\ %{}) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, w)

    :ok =
      Instance.update_creature({w, 1}, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: 100}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, Map.merge(%{faction1: 219, faction2: 219, entity_type: 0}, overrides))
        |> Map.put(:spawn_position, position)
      end)

    guid
  end

  # A "connection": the packets and messages the zone sends it reach the test.
  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          other -> send(test, {:conn, other})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Tester",
      level: 1,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{id: @character_id, class: 1, race: 1, level: 1, total_xp: 0, faction_id: 167}
    :ok = Instance.enter(zone, player, character, conn)
    EntityId.player(@character_id)
  end

  # ClientActivateUnitCast on a unit; a ClientSideInteraction activate spell (the Veggie
  # Cannon's) is answered yes, as the client's window would (ClientSpellClientSideInteraction).
  defp press(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      300 -> :ok
    end
  end

  # A creature of TargetGroup `group` (or the creature itself when `data` names one).
  defp creature_of(data) do
    if match?({:ok, _}, BezgelorData.Store.get_creature_full(data)) do
      data
    else
      :creatures_full
      |> BezgelorData.Store.list()
      |> Enum.find_value(fn c ->
        id = Map.get(c, :ID) || Map.get(c, :id)
        if data in Relations.target_groups(id), do: id
      end)
    end
  end

  defp save(quest_id, objectives, extra \\ %{}) do
    MemoryStore.save_quest(
      @character_id,
      Map.merge(%{id: quest_id, state: 1, flags: 2, objectives: objectives, reset: nil}, extra)
    )
  end

  defp quest(quest_id), do: MemoryStore.dump(@character_id).quests[quest_id]

  defp eventually(fun, timeout \\ 3_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    wait(fun, deadline)
  end

  defp wait(fun, deadline) do
    cond do
      fun.() -> true
      System.monotonic_time(:millisecond) > deadline -> false
      true -> Process.sleep(25) && wait(fun, deadline)
    end
  end

  describe "credit when the activation succeeds" do
    # Creature 39272 (quest 7754, objective 2 of 4): its activate spell 41645 is a 2000 ms cast
    # without propertyFlags 0x200 ("Stationary"), so it is Mobile, with a 6 m range. The
    # unit's objective (SucceedCSI, 39272) follows one finished step.
    test "the objective credits after the cast completes; moving during a Mobile cast doesn't stop it",
         %{zone: zone, w: w} do
      refute BezgelorWorld.Spell.CastMethod.moving_interrupted?(%{id: 41_645})
      save(7754, [1, 0, 0, 0])
      bot = spawn_creature(w, 39_272, @pos)
      guid = enter(zone, connection())

      Instance.activate_unit(zone, guid, bot, :cast, 77)
      Process.sleep(300)
      # Nothing yet: the spell is still casting.
      assert quest(7754).objectives == [1, 0, 0, 0]
      # A real move after the first second, before the cast ends (bez-i8x: movement cancels
      # only a Stationary cast).
      Process.sleep(850)
      Instance.player_moved(zone, guid, at(3), nil)
      assert eventually(fn -> Enum.at(quest(7754).objectives, 1) == 1 end, 2_000)
    end

    # Creature 12537, a Captive Exile of quest 3781 (Northern Wilds, ActivateEntity x3 on
    # target group 2143): its activate spell 34512 has propertyFlags 0x200 ("Stationary") and
    # the unit's activateSpellCastTime is 1500 ms. A real move after the grace cancels the
    # cast (CasterMovement) and nothing counts; standing still, the next use counts.
    test "a Stationary activate cast that the player's movement cancels credits nothing", %{zone: zone, w: w} do
      assert 2143 in Relations.target_groups(12_537)
      assert BezgelorWorld.Spell.CastMethod.moving_interrupted?(%{id: 34_512})
      save(3781, [0])
      captive = spawn_creature(w, 12_537, at(1))
      guid = enter(zone, connection())

      Instance.activate_unit(zone, guid, captive, :cast, 77)
      Process.sleep(1_150)
      Instance.player_moved(zone, guid, at(-3), nil)
      assert_receive {:sent, :server_spell_interrupted1, data}, 1_000
      {:ok, _cast_id, r} = data |> PacketReader.new() |> PacketReader.read_uint32()
      assert {:ok, 0x22, _} = PacketReader.read_bits(r, 9)
      Process.sleep(800)
      assert quest(3781).objectives == [0]

      Instance.player_moved(zone, guid, @pos, nil)
      Instance.activate_unit(zone, guid, captive, :cast, 78)
      assert eventually(fn -> quest(3781).objectives == [1] end, 4_000)
    end
  end

  describe "a unit advances an objective once per player" do
    # A VirtualCollect objective with a TargetGroup (count 3, quest 3160 objective 4163):
    # pressing one member of the group three times is one, three members are three.
    test "re-pressing one unit of a group objective credits once", %{zone: zone, w: w} do
      {:ok, info} = Info.get(3160)
      index = Enum.find_index(info.objectives, &(&1.id == 4163))
      objective = Enum.at(info.objectives, index)
      assert objective.type == 32 and objective.count == 3

      creature_id =
        :creatures_full
        |> BezgelorData.Store.list()
        |> Enum.find_value(fn c ->
          id = Map.get(c, :ID) || Map.get(c, :id)
          if objective.target_group in Relations.target_groups(id), do: id
        end)

      save(3160, List.duplicate(0, length(info.objectives)))
      guid = enter(zone, connection())
      units = for n <- 1..3, do: spawn_creature(w, creature_id, at(n))
      progress = fn -> Enum.at(quest(3160).objectives, index) end

      [first, second, third] = units
      for _ <- 1..4, do: press(zone, guid, first)
      assert eventually(fn -> progress.() == 1 end)
      Process.sleep(300)
      assert progress.() == 1

      press(zone, guid, second)
      assert eventually(fn -> progress.() == 2 end)
      press(zone, guid, third)
      assert eventually(fn -> progress.() == 3 end)
    end

    test "The Big Bang casts only once per panel", %{zone: zone, w: w} do
      id = 4812
      panel_id = 19_232
      # The captured panels have distinct checklist indices, including bit 5
      # even though only four of the six panels are needed.
      used = spawn_creature(w, panel_id, at(1), %{entity_type: 10, quest_checklist_idx: 5})
      fresh = spawn_creature(w, panel_id, at(2), %{entity_type: 10, quest_checklist_idx: 4})
      save(id, [2, 0], %{checklist: %{0 => 3}})
      guid = enter(zone, connection())

      Instance.activate_unit(zone, guid, used, :cast, 81)
      assert_receive {:sent, :server_spell_confirm_cast, <<81::little-32, _::binary>>}, 1_000
      assert eventually(fn -> quest(id).objectives == [3, 0] end)
      assert quest(id).checklist[0] == 35

      Instance.activate_unit(zone, guid, used, :cast, 82)

      {:ok, writer} =
        BezgelorProtocol.Packets.World.ServerSpellCastResult.write(
          %BezgelorProtocol.Packets.World.ServerSpellCastResult{
            client_spell_cast_unique_id: 82,
            spell4_id: 38_392,
            cast_result: 0x11
          },
          BezgelorProtocol.PacketWriter.new()
        )

      refusal = BezgelorProtocol.PacketWriter.to_binary(writer)
      assert_receive {:sent, :server_spell_cast_result, ^refusal}, 1_000
      refute_received {:sent, :server_spell_confirm_cast, <<82::little-32, _::binary>>}
      assert quest(id).objectives == [3, 0]

      Instance.activate_unit(zone, guid, fresh, :cast, 83)
      assert_receive {:sent, :server_spell_confirm_cast, <<83::little-32, _::binary>>}, 1_000
      assert eventually(fn -> hd(quest(id).objectives) == 4 end)
      assert quest(id).checklist[0] == 51
    end

    # Quest 2716: four sequential steps on one Veggie Cannon.
    test "sequential objectives on one unit still chain, and it is hidden after the last it can serve",
         %{zone: zone, w: w} do
      save(2716, [0, 0, 0, 0])
      conn = connection()
      guid = enter(zone, conn)
      cannon = spawn_creature(w, creature_of(7821), @pos)
      BezgelorWorld.CreatureViewers.add(cannon, conn)

      press(zone, guid, cannon)
      assert eventually(fn -> Enum.take(quest(2716).objectives, 3) == [1, 0, 0] end)
      refute_receive {:sent, :server_entity_destroy, _}, 200
      press(zone, guid, cannon)
      assert eventually(fn -> Enum.take(quest(2716).objectives, 3) == [1, 1, 0] end)
      refute_receive {:sent, :server_entity_destroy, _}, 200
      press(zone, guid, cannon)
      assert eventually(fn -> Enum.take(quest(2716).objectives, 3) == [1, 1, 1] end)

      # Nothing is left that it can serve: gone from this player's view, for good.
      assert_receive {:sent, :server_entity_destroy, _}, 1_000
      assert_receive {:conn, {:hide_creature, ^cannon}}, 1_000
    end

    test "the used unit is part of the quest and survives a reload of the log", %{zone: zone, w: w} do
      save(2716, [0, 0, 0, 0])
      guid = enter(zone, connection())
      cannon = spawn_creature(w, creature_of(7821), @pos)
      press(zone, guid, cannon)
      assert eventually(fn -> Map.get(quest(2716), :used_units, []) != [] end)

      reloaded = QuestLog.new(MemoryStore.load(@character_id))
      stored = quest(2716).used_units
      assert reloaded.quests[2716].used_units == stored
      assert [{3355, {_, [_, _, _, _]}, at}] = stored
      assert is_integer(at) and at > 1_700_000_000_000

      # A new session of the same character: the same cannon credits nothing again.
      Instance.leave(zone, guid)
      guid = enter(zone, connection())
      press(zone, guid, cannon)
      Process.sleep(300)
      # (The first step is not credited twice; the cannon serves the next one.)
      assert Enum.take(quest(2716).objectives, 3) == [1, 1, 0]
    end

    test "the database keeps the used units with the quest" do
      {_account, character} = account_with_character()
      used = [{3355, {7821, [1.0, 2.0, 3.0, 5]}, 1_700_000_000_123}]
      quest = %{id: 2716, state: 1, flags: 2, objectives: [1, 0, 0, 0], reset: nil, used_units: used}
      DbStore.save_quest(character.id, quest)
      # (Wall-clock ms, through the JSON column and back.)
      assert [%{used_units: ^used, objectives: [1, 0, 0, 0]}] = DbStore.load(character.id)

      # Progress saved without units (an abandoned and re-accepted quest) clears them.
      DbStore.save_quest(character.id, Map.delete(quest, :used_units))
      assert [%{} = loaded] = DbStore.load(character.id)
      refute Map.has_key?(loaded, :used_units)
    end
  end

  describe "a unit's next life" do
    test "a unit used, killed and respawned at the same spot counts again", %{zone: zone, w: w} do
      save(5593, [0, 0])
      conn = connection()
      guid = enter(zone, conn)
      mine = spawn_creature(w, 24_251, @pos)
      progress = fn -> hd(quest(5593).objectives) end

      press(zone, guid, mine)
      assert eventually(fn -> progress.() == 1 end)
      press(zone, guid, mine)
      Process.sleep(300)
      assert progress.() == 1

      # (What a corpse's respawn does: the same guid, a new life.)
      send(GenServer.whereis(Instance.via_tuple(w, 1)), {:respawn_creature, mine})
      _ = Instance.info(zone)
      press(zone, guid, mine)
      assert eventually(fn -> progress.() == 2 end)
    end

    test "a used-up unit that respawns comes back into the view of the player who used it",
         %{zone: zone, w: w} do
      save(5593, [0, 0])
      conn = connection()
      guid = enter(zone, conn)
      mine = spawn_creature(w, 24_251, @pos)
      BezgelorWorld.CreatureViewers.add(mine, conn)

      # (The Disarm takes the mine's Creature2 activateSpellCastTime, 2 s.)
      press(zone, guid, mine)
      assert_receive {:conn, {:hide_creature, ^mine}}, 3_500

      # Its next life is a unit again for them: shown with it, not when their record of the
      # last one runs out.
      BezgelorWorld.CreatureViewers.remove(mine, conn)
      send(GenServer.whereis(Instance.via_tuple(w, 1)), {:respawn_creature, mine})
      assert_receive {:sent, :server_entity_create, <<^mine::little-32, _::bits>>}, 1_000
    end

    test "a record holds for the respawn period from the use, wherever a clock slot would end" do
      key = {24_251, [1.0, 2.0, 3.0, 9]}
      ref = {key, 60_000}
      now = System.system_time(:millisecond)
      quest = fn at -> %{id: 5593, used_units: [{8247, key, at}]} end

      # Just inside the period (a use 59.9 s ago) the unit is still used, just outside it is not,
      # however the wall clock sits against any 60 s boundary.
      assert QuestLog.unit_used?(quest.(now - 59_900), 8247, ref)
      refute QuestLog.unit_used?(quest.(now - 60_100), 8247, ref)
      assert QuestLog.unit_expires_in(quest.(now - 59_900), ref) in 1..200
      assert QuestLog.unit_expires_in(quest.(now - 60_100), ref) == nil
      # A different life of the same spawn is another unit.
      refute QuestLog.unit_used?(quest.(now), 8247, {{24_251, [1.0, 2.0, 3.0, 10]}, 60_000})
    end

    test "a used-up unit counts again only after a full respawn period", %{zone: zone, w: w} do
      save(5593, [0, 0])
      guid = enter(zone, connection())
      mine = spawn_creature(w, 24_251, @pos, %{respawn_time_ms: 1_500})
      progress = fn -> hd(quest(5593).objectives) end

      press(zone, guid, mine)
      assert eventually(fn -> progress.() == 1 end)
      first_use = System.monotonic_time(:millisecond)

      # Inside the period: nothing, however often it is pressed.
      Process.sleep(500)
      press(zone, guid, mine)
      Process.sleep(200)
      assert progress.() == 1

      # A full period after the first use it is a unit again.
      Process.sleep(max(1_700 - (System.monotonic_time(:millisecond) - first_use), 0))
      press(zone, guid, mine)
      assert eventually(fn -> progress.() == 2 end)
    end

    test "abandoning the quest shows its spent units again", %{zone: zone, w: w} do
      save(5593, [0, 0])
      conn = connection()
      guid = enter(zone, conn)
      mine = spawn_creature(w, 24_251, @pos)
      BezgelorWorld.CreatureViewers.add(mine, conn)

      # (The Disarm takes the mine's Creature2 activateSpellCastTime, 2 s.)
      press(zone, guid, mine)
      assert_receive {:conn, {:hide_creature, ^mine}}, 3_500

      Instance.quest_abandon(zone, guid, 5593)
      assert_receive {:conn, {:unhide_creature, ^mine}}, 1_000

      # Taken again, the quest counts it afresh and hides it again.
      save(5593, [0, 0])
      Instance.leave(zone, guid)
      conn = connection()
      guid = enter(zone, conn)
      BezgelorWorld.CreatureViewers.add(mine, conn)
      press(zone, guid, mine)
      assert eventually(fn -> hd(quest(5593).objectives) == 1 end)
      assert_receive {:conn, {:hide_creature, ^mine}}, 3_500
    end

    test "a unit that gives a quest the player has not taken is not hidden", %{zone: zone, w: w} do
      {quest_id, creature_id, count, index} = giver_target()
      save(quest_id, List.duplicate(0, count))
      conn = connection()
      guid = enter(zone, conn)
      unit = spawn_creature(w, creature_id, @pos)
      BezgelorWorld.CreatureViewers.add(unit, conn)

      press(zone, guid, unit)
      assert eventually(fn -> Enum.at(quest(quest_id).objectives, index) > 0 end)
      refute_receive {:sent, :server_entity_destroy, _}, 300
      refute_receive {:conn, {:hide_creature, _}}, 100
    end
  end

  # A quest whose first objective is activating a creature that also gives another quest,
  # with an instant, non-CSI activate spell.
  defp giver_target do
    alias BezgelorData.Store

    found =
      for q <- 1..12_000,
          {:ok, info} <- [Info.get(q)],
          {%{type: 5, data: c} = o, index} <- Enum.with_index(info.objectives),
          index == 0 or not Info.sequential?(o),
          is_integer(c) and c > 0,
          {:ok, creature} <- [Store.get_creature_full(c)],
          (Map.get(creature, :spell4IdActivate00) || 0) == 0,
          Enum.any?(Relations.given_by(c), &(&1 != q)),
          do: {q, c, length(info.objectives), index}

    hd(found)
  end

  describe "hiding a used unit" do
    test "the view sync does not bring a hidden unit back", %{zone: zone, w: w} do
      unit = spawn_creature(w, 24_251, @pos)
      session = %{world_id: w, instance_id: 1, entity: %{position: @pos}, visible_creatures: MapSet.new()}

      synced = CreatureView.maybe_sync(%{session_data: session})
      assert unit in synced.session_data.visible_creatures

      # The zone's message to the connection, handled by the connection.
      {:noreply, state} =
        Connection.handle_info({:hide_creature, unit}, %{session_data: synced.session_data})

      refute unit in state.session_data.visible_creatures
      assert unit in state.session_data.hidden_creatures

      session = Map.put(state.session_data, :last_view_sync, nil)
      again = CreatureView.maybe_sync(%{session_data: session})
      refute unit in again.session_data.visible_creatures
      _ = zone
    end

    test "an NPC credited by talking to it is not hidden", %{zone: zone, w: w} do
      save(5593, [0, 0])
      conn = connection()
      guid = enter(zone, conn)
      mine = spawn_creature(w, 24_251, @pos)
      BezgelorWorld.CreatureViewers.add(mine, conn)

      Instance.entity_interact(zone, guid, mine)
      assert eventually(fn -> quest(5593).objectives != [0, 0] end)
      refute_receive {:sent, :server_entity_destroy, _}, 300
      refute_receive {:conn, {:hide_creature, _}}, 100
    end
  end
end
