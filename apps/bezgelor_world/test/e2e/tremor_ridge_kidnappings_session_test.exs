defmodule BezgelorWorld.E2E.TremorRidgeKidnappingsSessionTest do
  @moduledoc """
  Quest 4520, "Tremor Ridge Kidnappings" (#1499), through a headless client.
  The cage stays in view and the quest checklist update drives its animation.
  Only the captive paired with that cage runs out and despawns.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Accounts
  alias BezgelorProtocol.{PacketReader, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @quest 4520
  @world 51
  @ravine 26
  @instance {@world, 1}

  setup_all do
    # The first Algoroc entry can time out while its captured spawns finish loading.
    {:ok, instance} = InstanceSupervisor.get_or_start_instance(@world, 1)
    assert %{creature_count: count} = GenServer.call(instance, :info, 120_000)
    assert count > 0

    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_tremor_ridge_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_tremor_ridge_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_tremor_ridge_listener)}
  end

  test "the cage near the report opens on checklist credit and only its own Rustic escapes", %{
    port: port
  } do
    position = {3289.19, -1024.35, -4403.22}
    client = enter(port, position, [1, 1, 1, 0], %{2 => 1})
    {x, y, z} = position
    observer = enter(port, {x, y, z + 1.0}, [1, 1, 1, 0], %{2 => 1})
    cage = spawn_guid(position, 13_677, 246)
    captive = spawn_guid(position, 16_936, 544)

    next_position = {3292.4, -1023.97, -4385.76}
    next_cage = spawn_guid(next_position, 13_677, 247)
    next_captive = spawn_guid(next_position, 16_689, 486)
    assert_created(client, [cage, captive, next_cage, next_captive])
    assert_created(observer, [cage, captive])
    observer = TestClient.clear(observer)

    # The report began with one cage counted. This cage sets bit 6; the earlier bit stays set.
    {client, packets} = activate(client, cage, captive, {2, 65})
    refute Enum.any?(packets, &destroy?(&1, next_cage))
    refute Enum.any?(packets, &destroy?(&1, next_captive))
    refute Enum.any?(packets, &run?(&1, next_captive))

    {observer, observed} = TestClient.collect(observer, 250)
    refute Enum.any?(observed, &destroy?(&1, captive))
    refute Enum.any?(observed, &run?(&1, captive))
    TestClient.close(observer)
    TestClient.close(client)
  end

  test "a player entering with the cage already checked sees the cage but not its captive", %{
    port: port
  } do
    position = {3289.19, -1024.35, -4403.22}
    client = enter(port, position, [1, 1, 2, 0], %{2 => 65})
    cage = spawn_guid(position, 13_677, 246)
    captive = spawn_guid(position, 16_936, 544)
    next_captive = spawn_guid({3292.4, -1023.97, -4385.76}, 16_689, 486)

    assert_created(client, [cage, next_captive])
    refute captive in created_guids(client)

    # There is no current used-unit record, as after its cooldown. The saved bit still blocks credit.
    client =
      client
      |> TestClient.clear()
      |> TestClient.send_packet(:client_activate_unit_cast, Wire.activate_unit(1, cage))

    {client, packets} = collect_until(client, &cage_cast_finished?(&1, cage))
    assert cage_cast_finished?(packets, cage), "the repeat activation did not finish"
    refute Enum.any?(packets, fn {opcode, _} -> opcode == :server_quest_objective_update end)
    TestClient.close(client)
  end

  test "the separate cage credits Ellie's objective and then Ellie runs out", %{port: port} do
    position = {3034.55, -1005.64, -4300.39}
    client = enter(port, position, [1, 1, 6, 0], %{2 => 63})
    cage = spawn_guid(position, 20_263, 1561)
    ellie = spawn_guid(position, 20_264, 1562)
    assert_created(client, [cage, ellie])

    {client, _packets} = activate(client, cage, ellie, {3, 1})
    TestClient.close(client)
  end

  defp enter(port, {x, y, z}, objectives, checklist) do
    {account, character} =
      account_with_character(%{
        level: 6,
        world_id: @world,
        world_zone_id: @ravine,
        location_x: x - 1.0,
        location_y: y,
        location_z: z
      })

    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    :ok =
      MemoryStore.save_quest(character.id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        checklist: checklist,
        reset: nil
      })

    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command, :server_item_add])
      |> TestClient.hello_realm(account.id, session_key, account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    client =
      TestClient.send_packet(
        client,
        :client_character_select,
        Wire.character_select(character.id)
      )

    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    client = TestClient.send_packet(client, :client_entered_world, Wire.entered_world(@ravine))
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, _} = TestClient.collect(client, 500)
    client
  end

  defp spawn_guid(position, creature_id, spawn_id) do
    assert [%{entity: %{guid: guid}}] =
             Enum.filter(Instance.creatures_in_range(@instance, position, 2.0), fn creature ->
               match?(
                 %{entity: %{creature_id: ^creature_id}, spawn_def: %{id: ^spawn_id}},
                 creature
               )
             end)

    guid
  end

  defp created_guids(client) do
    for {:server_entity_create, <<guid::little-32, _::binary>>} <- client.inbox, do: guid
  end

  defp assert_created(client, guids) do
    visible = created_guids(client)

    for guid <- guids do
      assert guid in visible, "unit #{guid} was not shown to the client"
    end
  end

  defp activate(client, cage, captive, {index, progress}) do
    client =
      client
      |> TestClient.clear()
      |> TestClient.send_packet(:client_activate_unit_cast, Wire.activate_unit(1, cage))

    {client, update} = TestClient.expect(client, :server_quest_objective_update, 10_000)
    assert Wire.objective_update(update) == {@quest, index, progress}

    {client, packets} =
      collect_until(client, fn packets -> Enum.any?(packets, &destroy?(&1, captive)) end)

    refute Enum.any?(packets, &destroy?(&1, cage)), "the cage disappeared instead of animating"

    run = Enum.find_index(packets, &run?(&1, captive))
    gone = Enum.find_index(packets, &destroy?(&1, captive))

    assert is_integer(run) and is_integer(gone) and run < gone,
           "captive #{captive}: running packet #{inspect(run)}, destroy packet #{inspect(gone)}"

    {client, packets}
  end

  defp collect_until(client, seen?) do
    Enum.reduce_while(1..32, {client, []}, fn _, {client, _} ->
      {client, packets} = TestClient.collect(client, 250)
      if seen?.(packets), do: {:halt, {client, packets}}, else: {:cont, {client, packets}}
    end)
  end

  defp cage_cast_finished?(packets, cage) do
    finished = for {:server_spell_finish, <<id::little-32>>} <- packets, do: id

    Enum.any?(packets, fn
      {:server_spell_confirm_cast, <<1::little-32, id::little-32, ^cage::little-32, _::binary>>} ->
        id in finished

      _ ->
        false
    end)
  end

  defp destroy?({:server_entity_destroy, <<guid::little-32, _::binary>>}, guid), do: true
  defp destroy?(_, _), do: false

  # CreatureMovement.path_commands/2 starts with SetState (24), Move | OnGround (0x102).
  # Do not count a rotation or idle update as evidence the captive ran.
  defp run?({:server_entity_command, <<guid::little-32, _time::little-32, data::binary>>}, guid) do
    with {:ok, _reset, reader} <- PacketReader.read_bit(PacketReader.new(data)),
         {:ok, 1, reader} <- PacketReader.read_bit(reader),
         {:ok, count, reader} when count > 0 <- PacketReader.read_bits(reader, 5),
         {:ok, 24, reader} <- PacketReader.read_bits(reader, 5),
         {:ok, 0x102, _} <- PacketReader.read_bits(reader, 32) do
      true
    else
      _ -> false
    end
  end

  defp run?(_, _), do: false
end
