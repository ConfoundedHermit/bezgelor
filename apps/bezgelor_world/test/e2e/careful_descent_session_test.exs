defmodule BezgelorWorld.E2E.CarefulDescentSessionTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  alias BezgelorCore.EntityId
  alias BezgelorDb.Accounts
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorProtocol.Packets.World.ServerChallengeResult
  alias BezgelorWorld.{Challenge, TestClient}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @challenge 415
  @world {22, 1}
  @world_zone 495
  @start {-5158.449219, -918.567383, -226.470581}
  @finish {-5182.891113, -979.410645, -249.092285}
  @moduletag timeout: 180_000

  setup_all do
    # World entry has a shorter timeout than a cold Deradune's spawns and challenge indexes.
    :ok = Challenge.warm()

    if is_nil(GenServer.whereis(Instance.via_tuple(22, 1))) do
      {:ok, zone} = InstanceSupervisor.start_instance(22, 1)
      on_exit(fn -> InstanceSupervisor.stop_instance(22, 1) end)
      :sys.get_state(zone, 60_000)
    end

    listener = :e2e_careful_descent_listener

    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: listener
      )

    on_exit(fn -> TcpListener.stop(listener) end)
    {:ok, port: TcpListener.get_port(listener)}
  end

  setup %{port: port} do
    {x, y, z} = @start

    {account, character} =
      account_with_character(
        faction_id: 166,
        world_id: elem(@world, 0),
        world_zone_id: @world_zone,
        location_x: x,
        location_y: y,
        location_z: z,
        level: 8
      )

    key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(key))

    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command, :server_item_add])
      |> TestClient.hello_realm(account.id, key, account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<@world_zone::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    client = client |> expect_result(:unlock) |> activate() |> expect_result(:activate)

    {:ok, client: client, guid: EntityId.player(character.id)}
  end

  test "a damaging landing fails Careful Descent instead of awarding it at the base", %{
    client: client,
    guid: guid
  } do
    before = health(guid)

    # Supply the detector's measured drop so the test needs no terrain file or timed movement packets.
    assert :ok = Instance.fall_landed(@world, guid, 39.0)
    assert health(guid) < before

    client = TestClient.send_packet(client, :client_entity_command, Wire.move(0, @finish))
    {client, code, text_id} = next_result(client)
    assert code == ServerChallengeResult.result(:generic_fail)
    assert text_id == 250_553

    %{challenges: challenges} = Instance.activity(@world, {:player_challenges, guid})
    refute Challenge.active?(challenges, @challenge)
    assert %{failure_count: 1, completion_count: 0} = challenges.records[@challenge]
    close(client, guid)
  end

  test "a landing that takes no health still allows completion", %{client: client, guid: guid} do
    before = health(guid)
    assert :ok = Instance.fall_landed(@world, guid, 10.0)
    assert health(guid) == before

    client
    |> TestClient.send_packet(:client_entity_command, Wire.move(0, @finish))
    |> expect_result(:completed)
    |> close(guid)
  end

  test "entering the finish does not award the challenge while a fall is pending", %{
    client: client,
    guid: guid
  } do
    %{challenges: challenges} = Instance.activity(@world, {:player_challenges, guid})
    now = System.system_time(:millisecond)
    ctx = %{position: @finish, zones: [483], fall_pending?: true}
    assert {^challenges, []} = Challenge.tick(challenges, now, ctx)

    {finished, out} = Challenge.tick(challenges, now, %{ctx | fall_pending?: false})
    refute Challenge.active?(finished, @challenge)

    assert {:send, %ServerChallengeResult{challenge_id: @challenge, result: :completed, data: 1}} in out

    close(client, guid)
  end

  defp close(client, guid) do
    TestClient.close(client)
    wait_until(fn -> Instance.get_entity(@world, guid) == :error end)
  end

  defp health(guid) do
    {:ok, entity} = Instance.get_entity(@world, guid)
    entity.health
  end

  defp activate(client) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(@challenge, 14)
      |> PacketWriter.write_bits(1, 5)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_challenge_choice, payload)
  end

  defp expect_result(client, wanted) do
    {client, code, _data} = next_result(client)
    assert code == ServerChallengeResult.result(wanted)
    client
  end

  defp next_result(client) do
    {client, payload} = TestClient.expect(client, :server_challenge_result, 10_000)
    {:ok, id, reader} = PacketReader.read_bits(PacketReader.new(payload), 14)
    {:ok, code, reader} = PacketReader.read_bits(reader, 5)
    {:ok, data, _} = PacketReader.read_bits(reader, 32)
    if id == @challenge, do: {client, code, data}, else: next_result(client)
  end
end
