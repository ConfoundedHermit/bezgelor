defmodule BezgelorWorld.E2E.FieryDistractionSessionTest do
  use BezgelorDb.DataCase

  alias BezgelorDb.Accounts
  alias BezgelorProtocol.{ClientOracle, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.{Creatures, Instance, VisibilityGates}

  @world 426
  @quest 3886
  @hut 13_623
  @flame 16_726
  @hut_at {4686.26, -728.686, -5629.95}
  @hut_index 5

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_fiery_distraction_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_fiery_distraction_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_fiery_distraction_listener)}
  end

  test "each fire uses its own captured hut's position and checklist bit" do
    {:ok, defs, _} = Creatures.world_spawn_defs(@world)

    points = fn id ->
      for %{creature_id: ^id} = defn <- defs,
          do: {defn.quest_checklist_idx, defn.position}
    end

    huts = Enum.sort(points.(@hut))
    assert Enum.map(huts, &elem(&1, 0)) == Enum.to_list(0..8)
    assert Enum.sort(points.(@flame)) == huts
  end

  test "the flame gate follows each player's hut bits until the quest is turned in" do
    zone = %{
      creatures: %{
        1 => %{entity: %{creature_id: @flame}, spawn_def: %{quest_checklist_idx: 5}},
        2 => %{entity: %{creature_id: @flame}, spawn_def: %{quest_checklist_idx: 7}}
      }
    }

    gates = VisibilityGates.index(zone)

    log = fn state, count, bits ->
      QuestLog.new([
        %{
          id: @quest,
          state: QuestLog.state(state),
          flags: 2,
          objectives: [1, count],
          checklist: %{1 => bits},
          reset: nil
        }
      ])
    end

    assert VisibilityGates.hidden(zone, gates, QuestLog.new()) == MapSet.new([1, 2])
    assert VisibilityGates.hidden(zone, gates, log.(:accepted, 1, 32)) == MapSet.new([2])
    assert VisibilityGates.hidden(zone, gates, log.(:accepted, 1, 128)) == MapSet.new([1])
    assert VisibilityGates.hidden(zone, gates, log.(:achieved, 3, 161)) == MapSet.new()
    assert VisibilityGates.hidden(zone, gates, log.(:completed, 3, 161)) == MapSet.new([1, 2])
  end

  test "lighting one hut sends its fire, leaves the hut in view, and does not light its neighbors",
       %{port: port} do
    {x, y, z} = @hut_at

    {account, character} =
      account_with_character(%{
        world_id: @world,
        world_zone_id: 604,
        level: 4,
        location_x: x + 1.0,
        location_y: y,
        location_z: z
      })

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    # The player has picked up a torch, but has not yet lit any hut.
    MemoryStore.save_quest(character.id, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: [1, 0],
      reset: nil
    })

    client = log_in(port, account, character)
    zone = {@world, 1}
    creatures = Instance.creatures_in_range(zone, @hut_at, 150.0, true)

    assert %{entity: %{guid: hut}} =
             Enum.find(creatures, fn c ->
               c.entity.creature_id == @hut and c.spawn_def.quest_checklist_idx == @hut_index
             end)

    flames =
      for %{entity: %{creature_id: @flame, guid: id}, spawn_def: %{quest_checklist_idx: bit}} <-
            creatures,
          into: %{},
          do: {id, bit}

    {client, before_use} = TestClient.collect(client, 350)
    refute Enum.any?(before_use, &flame_create?(&1, flames))

    client =
      TestClient.send_packet(client, :client_activate_unit_cast, Wire.activate_unit(1, hut))

    {client, _} = TestClient.expect(client, :server_quest_objective_update, 15_000)
    {client, after_use} = TestClient.collect(client, 2_000)

    assert %{objectives: [1, 1], checklist: %{1 => 32}} =
             MemoryStore.dump(character.id).quests[@quest]

    assert [{:server_entity_create, <<flame::little-32, _::binary>> = payload}] =
             Enum.filter(after_use, &flame_create?(&1, flames))

    assert flames[flame] == @hut_index
    assert Enum.any?(creatures, &match?(%{entity: %{guid: ^flame, display_info: 25_428}}, &1))

    refute Enum.any?(after_use, fn
             {:server_entity_destroy, <<^hut::little-32, _::binary>>} -> true
             _ -> false
           end)

    if ClientOracle.available?(),
      do: assert(:ok = ClientOracle.accepts?(:server_entity_create, payload))

    TestClient.close(client)
  end

  defp flame_create?({:server_entity_create, <<guid::little-32, _::binary>>}, flames),
    do: Map.has_key?(flames, guid)

  defp flame_create?(_packet, _flames), do: false

  defp log_in(port, account, character) do
    key = :crypto.strong_rand_bytes(16)
    {:ok, _} = Accounts.update_session_key(account, Base.encode16(key))

    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command, :server_item_add])
      |> TestClient.hello_realm(account.id, key, account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)
      |> TestClient.send_packet(:client_character_select, <<character.id::little-64>>)
      |> TestClient.expect(:server_player_create)
      |> elem(0)
      |> TestClient.send_packet(:client_entered_world, <<0::little-16>>)

    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    client
  end
end
