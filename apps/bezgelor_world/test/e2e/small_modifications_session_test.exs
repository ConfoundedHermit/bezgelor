defmodule BezgelorWorld.E2E.SmallModificationsSessionTest do
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.Accounts
  alias BezgelorProtocol.{ClientOracle, PacketReader, TcpListener}
  alias BezgelorWorld.{TestClient, TestHelpers}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 180_000

  @deradune 22
  @zone {@deradune, 1}
  @holding_pen 1296
  @quest 5625
  @enhancer 30_849
  @unmodified 24_268
  @enhanced 24_266

  # Report 623 and the two nearby Unmodified Pumera captures (2098 and 2102).
  @report {-4792.2, -928.3, -1139.0}
  @first {-4792.269, -928.7734, -1143.618}
  @next {-4784.107, -929.0142, -1103.817}
  @next_approach {-4784.1, -929.0, -1100.0}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_small_modifications_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_small_modifications_listener) end)

    # Wait for the captured spawns to load before world entry's shorter timeout.
    pid =
      case List.keyfind(InstanceSupervisor.list_instances_for_zone(@deradune), 1, 0) do
        {1, pid} ->
          pid

        nil ->
          {:ok, pid} =
            InstanceSupervisor.start_instance(@deradune, 1, %{id: @deradune, name: "Deradune"})

          on_exit(fn ->
            if Process.alive?(pid), do: InstanceSupervisor.stop_instance(@deradune, 1)
          end)

          pid
      end

    :sys.get_state(pid, 120_000)
    {:ok, port: TcpListener.get_port(:e2e_small_modifications_listener)}
  end

  test "enhance, kill and enhance again in the Feralplain Holding Pen", %{port: port} do
    {client, player} = enter(port)
    {client, _} = expect_packet(client, :server_quest_spell_shortcut, &shortcut?(&1, 16486))
    {client, first} = enhance(client, player, 1, @report, @first)
    {client, _} = expect_packet(client, :server_quest_spell_shortcut, &shortcut?(&1, 8388))

    wait_for_enhancer(player)
    client = cast(client, 2, first, @report)

    {client, _} =
      expect_packet(client, :server_spell_cast_result, &(cast_result(&1) == {2, @enhancer, 0x11}))

    # Set the fixture's health so one client attack proves targetability and kill credit.
    :ok =
      Instance.update_creature(@zone, first, fn creature ->
        %{creature | entity: %{creature.entity | health: 1}}
      end)

    client =
      client
      |> TestClient.send_packet(:client_entity_select, Wire.entity_select(first))
      |> TestClient.send_packet(:client_cast_default_attack, Wire.default_attack())

    {client, _} =
      expect_packet(
        client,
        :server_quest_objective_update,
        &(Wire.objective_update(&1) == {@quest, 1, 125})
      )

    # The enhancer's caster condition requires the player to be out of combat.
    {client, _} =
      expect_packet(client, :server_unit_entered_combat, &match?(<<^player::little-32, 0>>, &1))

    client = TestClient.send_packet(client, :client_entity_command, Wire.move(0, @next_approach))
    TestHelpers.wait_until(fn -> close_to?(player, @next_approach) end)
    wait_for_enhancer(player)

    {client, second} = enhance(client, player, 3, @next_approach, @next)
    refute first == second
    TestClient.close(client)
  end

  test "a saved partial kill step retains the enhancer until the objective is finished" do
    assert Abilities.allowed?(QuestLog.new([quest([1, 250])]), @enhancer)
    refute Abilities.allowed?(QuestLog.new([quest([1, 1_000])]), @enhancer)
  end

  defp enter(port) do
    {account, character} =
      account_with_character(
        level: 11,
        class: 1,
        faction_id: 166,
        world_id: @deradune,
        world_zone_id: @holding_pen,
        location_x: elem(@report, 0),
        location_y: elem(@report, 1),
        location_z: elem(@report, 2)
      )

    session_key = :crypto.strong_rand_bytes(16)
    {:ok, _} = Accounts.update_session_key(account, Base.encode16(session_key))

    :ok = MemoryStore.save_quest(character.id, quest([0, 0]))

    on_exit(fn -> MemoryStore.reset(character.id) end)

    {client, _} =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command])
      |> TestClient.hello_realm(account.id, session_key, account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)

    client = TestClient.send_packet(client, :client_character_select, <<character.id::little-64>>)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    client = TestClient.send_packet(client, :client_entered_world, <<@holding_pen::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, EntityId.player(character.id)}
  end

  defp enhance(client, player, cast_id, from, target_position) do
    assert [%{entity: %{guid: original}}] = creatures_at(target_position, 2.0, @unmodified)
    assert creatures_at(target_position, 12.0, @enhanced) == []

    {client, _} =
      expect_packet(client, :server_entity_create, &match?(<<^original::little-32, _::bits>>, &1))

    client = cast(client, cast_id, original, from)

    client =
      if cast_id == 1 do
        {client, _} =
          expect_packet(
            client,
            :server_quest_objective_update,
            &(Wire.objective_update(&1) == {@quest, 0, 1})
          )

        client
      else
        client
      end

    replacement(client, player, original, target_position)
  end

  defp replacement(client, player, original, target_position) do
    {client, _} =
      expect_packet(client, :server_entity_destroy, &(Wire.destroyed_unit(&1) == original))

    assert [%{entity: %{guid: enhanced}, ai: %{state: :combat, target_guid: ^player}}] =
             creatures_at(target_position, 12.0, @enhanced)

    refute Enum.any?(
             creatures_at(target_position, 2.0, @unmodified),
             &(&1.entity.guid == original)
           )

    {client, create} =
      expect_packet(client, :server_entity_create, &match?(<<^enhanced::little-32, _::bits>>, &1))

    if ClientOracle.available?() do
      assert ClientOracle.accepts?(:server_entity_create, create) == :ok
    end

    {client, enhanced}
  end

  defp quest(objectives),
    do: %{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}

  defp cast(client, cast_id, target, from) do
    TestClient.send_packet(
      client,
      :client_cast_objective_ability,
      Wire.cast_objective_ability(cast_id, @enhancer, target, from)
    )
  end

  defp wait_for_enhancer(player) do
    TestHelpers.wait_until(
      fn -> not Map.has_key?(Instance.spell_state(@zone, player).cooldowns, @enhancer) end,
      5_000
    )
  end

  defp cast_result(data) do
    {:ok, id, reader} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell, reader} = PacketReader.read_bits(reader, 18)
    {:ok, result, _} = PacketReader.read_bits(reader, 9)
    {id, spell, result}
  end

  defp creatures_at(position, radius, id) do
    @zone
    |> Instance.creatures_in_range(position, radius)
    |> Enum.filter(&(&1.entity.creature_id == id))
  end

  defp close_to?(player, {x, y, z}) do
    {:ok, %{position: {px, py, pz}}} = Instance.get_entity(@zone, player)
    abs(px - x) < 1.0 and abs(py - y) < 1.0 and abs(pz - z) < 1.0
  end

  defp shortcut?(data, objective_id) do
    {:ok, spell, reader} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, reason, reader} = PacketReader.read_bits(reader, 3)
    {:ok, source, reader} = PacketReader.read_uint32(reader)
    {:ok, add, _} = PacketReader.read_bits(reader, 1)
    {spell, reason, source, add} == {@enhancer, 2, objective_id, 1}
  end

  defp expect_packet(client, opcode, matches?) do
    deadline = System.monotonic_time(:millisecond) + 12_000
    expect_packet(client, opcode, matches?, deadline, [])
  end

  defp expect_packet(client, opcode, matches?, deadline, skipped) do
    remaining = max(0, deadline - System.monotonic_time(:millisecond))
    {client, payload} = TestClient.expect(client, opcode, remaining)

    cond do
      matches?.(payload) -> {%{client | inbox: Enum.reverse(skipped, client.inbox)}, payload}
      remaining == 0 -> flunk("did not receive matching #{opcode}")
      true -> expect_packet(client, opcode, matches?, deadline, [{opcode, payload} | skipped])
    end
  end
end
