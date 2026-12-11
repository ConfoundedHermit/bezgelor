defmodule BezgelorWorld.E2E.HostileNegotiationsSessionTest do
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.EntityId
  alias BezgelorDb.Accounts
  alias BezgelorProtocol.TcpListener
  alias BezgelorWorld.{ProcessLookup, TestClient, TestHelpers, Warmup}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 300_000

  @quest 5511
  @world 22
  @world_zone 587
  @zone {@world, 1}
  @horn 23_991
  # Both objectives point to WorldLocation2 17672, beside the captured horn.
  @marker {-4806.474609, -896.589844, -1869.096680}
  @near_horn {-4808.0, -896.589844, -1869.0}
  @holdout {-4819.092, -896.5898, -1882.653}
  @outside {-4775.0, -896.5898, -1869.0}
  @first_wave [50_877, 50_878]
  @second_wave [50_880, 50_881]

  setup_all do
    # Let the cold zone finish loading the real spawns and static indexes before
    # the wire connection gets its shorter world-entry deadline.
    Warmup.run()
    assert {:ok, _info} = Info.get(@quest)
    prewarm_zone()

    name = :e2e_hostile_negotiations_listener

    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: name
      )

    on_exit(fn -> TcpListener.stop(name) end)
    {:ok, port: TcpListener.get_port(name)}
  end

  test "the horn opens the fight and only defeating both waves achieves the quest", %{port: port} do
    {x, y, z} = @near_horn

    {account, character} =
      account_with_character(%{
        race: 1,
        class: 4,
        level: 11,
        faction_id: 166,
        world_id: @world,
        world_zone_id: @world_zone,
        location_x: x,
        location_y: y,
        location_z: z
      })

    key = :crypto.strong_rand_bytes(16)
    {:ok, _} = Accounts.update_session_key(account, Base.encode16(key))
    guid = EntityId.player(character.id)

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    :ok =
      MemoryStore.save_quest(character.id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [0, 0],
        reset: nil
      })

    client = enter(port, account, key, character)
    client = move(client, guid, @marker, 1000)
    assert %{state: 1, objectives: [0, 0]} = quest(guid)
    assert living(@first_wave ++ @second_wave) == []

    [horn] =
      @zone
      |> Instance.creatures_in_range(@marker, 8.0)
      |> Enum.filter(&(&1.entity.creature_id == @horn))

    # Use the captured horn's real activate spell over the wire.
    client =
      client
      |> TestClient.clear()
      |> TestClient.send_packet(
        :client_activate_unit_cast,
        Wire.activate_unit(1, horn.entity.guid)
      )

    {client, update} = TestClient.expect(client, :server_quest_objective_update, 15_000)
    assert Wire.objective_update(update) == {@quest, 0, 1}

    client = move(client, guid, @near_horn, 1200)
    client = move(client, guid, @marker, 1400)
    {client, packets} = TestClient.collect(client, 750)

    refute Enum.any?(packets, &negotiation_credit?/1),
           "moving onto the marker credited the negotiation"

    assert %{state: 1, objectives: [1, 0]} = quest(guid)

    client = move(client, guid, @holdout, 1600)
    first = wave(@first_wave)
    assert living(@second_wave) == []

    client = move(client, guid, @outside, 1800)
    TestHelpers.wait_until(fn -> living(@first_wave ++ @second_wave) == [] end, 10_000)
    assert %{state: 1, objectives: [1, 0]} = quest(guid)

    # Returning gives a fresh, single copy of wave one with no second horn cast.
    client = move(client, guid, @holdout, 2000)
    retry = wave(@first_wave)
    assert MapSet.disjoint?(unit_ids(first), unit_ids(retry))
    assert living(@second_wave) == []

    # Drive deaths deterministically through the zone's normal creature-damage path.
    # The client still uses the real wire protocol for movement, activation and quest credit.
    defeat(retry, guid)
    second = wave(@second_wave)
    assert %{state: 1, objectives: [1, 0]} = quest(guid)

    defeat(second, guid)
    {client, update} = TestClient.expect(client, :server_quest_objective_update, 15_000)
    assert Wire.objective_update(update) == {@quest, 1, 1}
    {client, state} = TestClient.expect(client, :server_quest_state_change, 15_000)
    assert Wire.quest_state(state) == {@quest, 2}
    assert %{state: 2, objectives: [1, 1]} = quest(guid)
    TestClient.close(client)
  end

  defp prewarm_zone do
    pid =
      case ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, @zone) do
        nil ->
          {:ok, owned} = InstanceSupervisor.start_instance(@world, 1)

          on_exit(fn ->
            if ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, @zone) == owned do
              InstanceSupervisor.stop_instance(@world, 1)
            end
          end)

          owned

        running ->
          running
      end

    # The :load_spawns continuation runs before this instance handles calls.
    assert %{creature_count: count} = GenServer.call(pid, :info, 120_000)
    assert count > 0
  end

  defp enter(port, account, key, character) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command, :server_item_add])
      |> TestClient.hello_realm(account.id, key, account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)
      |> TestClient.send_packet(:client_character_select, Wire.character_select(character.id))

    {client, _} = TestClient.expect(client, :server_player_create, 60_000)

    client =
      TestClient.send_packet(client, :client_entered_world, Wire.entered_world(@world_zone))

    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  defp move(client, guid, {x, _y, z} = position, time) do
    client = TestClient.send_packet(client, :client_entity_command, Wire.move(time, position))

    TestHelpers.wait_until(fn ->
      case Instance.get_entity(@zone, guid) do
        {:ok, %{position: {px, _, pz}}} -> abs(px - x) < 0.25 and abs(pz - z) < 0.25
        _ -> false
      end
    end)

    client
  end

  defp quest(guid) do
    {:ok, snapshot} = Instance.command_snapshot(@zone, guid)
    snapshot.unit.quests.quests[@quest]
  end

  defp negotiation_credit?({:server_quest_objective_update, data}),
    do: Wire.objective_update(data) == {@quest, 1, 1}

  defp negotiation_credit?(_), do: false

  defp living(ids) do
    Instance.creatures_in_range(@zone, @holdout, 100.0)
    |> Enum.filter(&(&1.entity.creature_id in ids and &1.entity.health > 0))
  end

  defp wave(ids) do
    TestHelpers.wait_until(
      fn ->
        living(ids) |> Enum.map(& &1.entity.creature_id) |> Enum.sort() == Enum.sort(ids)
      end,
      15_000
    )

    living(ids)
  end

  defp unit_ids(creatures), do: MapSet.new(creatures, & &1.entity.guid)

  defp defeat(creatures, guid) do
    for creature <- creatures do
      Instance.damage_creature(@zone, creature.entity.guid, guid, 100_000_000)
    end
  end
end
