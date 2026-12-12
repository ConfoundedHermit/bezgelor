defmodule BezgelorWorld.E2E.ElderVaultTeleporterSessionTest do
  @moduledoc """
  Owner report 45 (bez-ucl), over the wire with the real pair: the Eldan Teleporters of the Elder Vault in Levian
  Bay (world 1387: the pad in Surfskitter Cave, `wl19336-wl20473:in`, the pad inside the vault, and the way up
  from it to Star-Comm Station, `wl19318-wl20473:out`). The report: "Using
  this teleporter puts me under the destination teleporter, and there's no teleportation effect"; the dev log showed
  each step carried the player twice.

    * The player lands on top of the far pad (its map marker, WorldLocation2 20473 / 19336), not at the captured
      pad unit at the pad's foot, 4.7 and 3.9 units lower.
    * Stepping on the pad plays the Eldan Teleporter's departure effect (Spell4 29073) and the arrival plays the
      re-entry effect (29569), through the zone's spell casts.
    * Movement the client sent before it took the control back (it stood on the pad it left) does not carry it
      again: the server waits for the client's acknowledgement of ServerMovementControl (0x0635).

  Every packet the server sends is checked by the real client's parser (the spell packets of both effects, the
  in-world teleport's entity command, loading screen and control), except the creature flood.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.{Teleporters, TestClient}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 600_000

  @world 1387
  @surfskitter_cave 1311
  @elder_vault 2599
  # The pad in Surfskitter Cave: its captured unit (the trigger) and its marker on top (WorldLocation2 19336).
  @outside_top {-2229.484, -978.953, -5188.834}
  # The Star-Comm Station pad: where retail lands a player on it (ServerChangeWorld 3460 -> 1387).
  @star_comm {-2690.8, -1027.7, -5877.9}
  # The pad inside the Elder Vault: its unit, and its marker (WorldLocation2 20473), where the player lands.
  @inside_pad {-2711.996, -1327.246, -5896.079}
  @inside_top {-2712.117, -1322.585, -5896.122}
  @depart 29_073
  @arrive 29_569
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_elder_vault_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_elder_vault_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_elder_vault_listener)}
  end

  setup do
    email = "e2evault#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    suffix =
      System.unique_integer([:positive])
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    # 15 units from the pad in Surfskitter Cave, the zone not known (as after the GM teleport of report 45: "entered
    # world zone_id=0 world_id=1387").
    {x, y, z} = @outside_top

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Vault" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 6,
        faction_id: 166,
        world_id: @world,
        world_zone_id: 0,
        location_x: x - 15.0,
        location_y: y,
        location_z: z
      })

    {:ok, account: account, email: email, session_key: session_key, character: character}
  end

  test "the Elder Vault pad carries the player once, onto the other pad's top, with the teleporter's effects",
       ctx do
    client = log_in(ctx)
    {x, y, z} = @outside_top
    assert distance(position(ctx), {x - 15.0, y, z}) < 1.0

    # Stored without a zone: with a zone map the server finds the interior from the markers, Surfskitter Cave
    # (the pad's marker, WorldLocation2 19336, 15 m away; the map shows the terrain's 1304 above the cave), or
    # keeps 0 without a map (BezgelorProtocol.WorldZone.interior_at/3).
    expected =
      case BezgelorData.ZoneMap.zone_at(@world, position(ctx)) do
        {:ok, _surface} -> @surfskitter_cave
        _ -> 0
      end

    assert eventually(fn -> entity(ctx).zone_id == expected end), "the unit's zone is #{entity(ctx).zone_id}"

    # The data: the real pair, landing on the markers.
    assert %{to: %{position: to}} = Teleporters.get("wl19336-wl20473:in")
    assert distance(to, @inside_top) < 0.01

    # Step onto the pad (on its top, as a player stands), then keep standing there: the client sends its position
    # until it has the server's ServerMovementControlRemove, so these moves reach the server after the teleport.
    # (The first move the zone sees is where it finds the player: one where it logged in, off the pad.)
    client =
      TestClient.send_packet(client, :client_entity_command, Wire.move(0, {x - 14.0, y, z}))

    Process.sleep(200)
    client = TestClient.clear(client)
    client = TestClient.send_packet(client, :client_entity_command, Wire.move(0, @outside_top))
    Process.sleep(Teleporters.carry_delay_ms() + 300)
    {ox, oy, oz} = @outside_top

    client =
      TestClient.send_packet(client, :client_entity_command, Wire.move(0, {ox + 0.3, oy, oz}))

    client =
      TestClient.send_packet(client, :client_entity_command, Wire.move(0, {ox + 0.6, oy, oz}))

    # Within the world: in place behind a loading screen; the client takes the control back (and acknowledges it).
    {client, _} = TestClient.expect(client, :server_loading_screen, 30_000)
    {client, _} = TestClient.expect(client, :server_movement_control, 30_000)

    landed =
      eventually(fn ->
        with p when p != nil <- safe_position(ctx), true <- distance(p, @inside_top) < 0.5, do: p
      end)

    assert landed,
           "the player is not on the pad inside the Elder Vault: #{inspect(safe_position(ctx))}"

    # On top of the pad, not at the unit under it (where report 45 stood, y -1326.3).
    assert elem(landed, 1) - elem(@inside_pad, 1) > 4.0

    # The moves sent from the pad it left did not carry it again: one teleport, and it stays.
    {client, packets} = TestClient.collect(client, 1_500)
    refute Enum.any?(packets, &match?({:server_loading_screen, _}, &1))
    assert distance(position(ctx), @inside_top) < 0.5

    # The effects: departure on the pad, re-entry on arrival, both cast on the player.
    started = spell_starts(packets)
    assert @depart in started, "no departure effect (#{@depart}): #{inspect(started)}"
    assert @arrive in started, "no arrival effect (#{@arrive}): #{inspect(started)}"

    auras = Instance.spell_state({@world, 1}, EntityId.player(ctx.character.id))[:auras] || []
    assert Enum.any?(auras, &(&1.spell4_id == @arrive))

    # The client reports the zone it landed in (the Elder Vault); the player unit takes it (what a bug report, /c
    # stuck and the other unit readers see).
    client =
      TestClient.send_packet(
        client,
        :client_zone_change,
        Wire.zone_change(@surfskitter_cave, @elder_vault)
      )

    assert eventually(fn -> entity(ctx).zone_id == @elder_vault end),
           "the unit's zone is #{entity(ctx).zone_id}"

    # Standing on the pad it arrived on: nothing. Walking off and back: carried out, up to the Star-Comm Station pad
    # (the vault pad's way out; the cave pad is a way in only).
    {ix, iy, iz} = @inside_top

    client =
      TestClient.send_packet(client, :client_entity_command, Wire.move(0, {ix, iy, iz + 1.0}))

    client =
      TestClient.send_packet(client, :client_entity_command, Wire.move(0, {ix, iy, iz + 12.0}))

    Process.sleep(200)
    client = TestClient.clear(client)
    client = TestClient.send_packet(client, :client_entity_command, Wire.move(0, @inside_top))
    {client, _} = TestClient.expect(client, :server_loading_screen, 30_000)
    {client, _} = TestClient.expect(client, :server_movement_control, 30_000)

    back =
      eventually(fn ->
        with p when p != nil <- safe_position(ctx), true <- distance(p, @star_comm) < 0.5, do: p
      end)

    assert back,
           "the player is not on the Star-Comm Station pad: #{inspect(safe_position(ctx))}"

    TestClient.close(client)
  end

  # -- "Automated Repairs" (5860): its call rings in Security Hub Sigma (reports 297, 403, 517, 518) --

  # The pad in the Elder Vault that carries the player into Security Hub Sigma ("wl20560-wl20474:in"),
  # and where it lands. Call 2596 (CommunicatorMessages: server started, WorldZone 1310, delivers 5860)
  # rings on entering Security Hub Sigma while "Seizing Control" (5859) is in the log and 5860 is not
  # (5860's Prerequisite 11845).
  @sigma_pad {-2598.845, -1324.152, -5953.972}
  @sigma_arrival {-1767.095, -1047.464, -6025.251}
  @security_hub_sigma 1310
  @elder_vault_door 2601
  @call_automated_repairs 2596

  test "the Automated Repairs call waits for the client to report Security Hub Sigma after the pad's move",
       ctx do
    {px, py, pz} = @sigma_pad

    {:ok, character} =
      Characters.update_position(ctx.character, %{
        location_x: px - 12.0,
        location_y: py,
        location_z: pz
      })

    ctx = %{ctx | character: character}
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    # The quests before "Seizing Control" are done, "Lighting the Way" (6780) of Levian Bay among them:
    # its call 7903 (WorldZone 1304) would ring on entering the Elder Vault, and the 10 s between calls
    # would hold 2596 back.
    for id <- [5856, 5857, 5867, 5868, 6789, 6780] do
      :ok =
        MemoryStore.save_quest(character.id, %{
          id: id,
          state: 3,
          flags: 0,
          objectives: [],
          reset: nil
        })
    end

    :ok =
      MemoryStore.save_quest(character.id, %{
        id: 5859,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0, 0, 0, 0],
        reset: nil
      })

    client = log_in(ctx)

    # In the Elder Vault (an interior the client reports), then onto the pad.
    client =
      TestClient.send_packet(client, :client_zone_change, Wire.zone_change(0, @elder_vault_door))

    client =
      TestClient.send_packet(client, :client_entity_command, Wire.move(0, {px - 11.0, py, pz}))

    Process.sleep(200)
    client = TestClient.clear(client)
    client = TestClient.send_packet(client, :client_entity_command, Wire.move(0, @sigma_pad))

    {client, before} = TestClient.collect(client, Teleporters.carry_delay_ms() + 2_000)
    assert Enum.any?(before, &match?({:server_loading_screen, _}, &1)), "no in-world teleport"

    assert eventually(fn -> distance(position(ctx), @sigma_arrival) < 1.0 end),
           "not in Security Hub Sigma: #{inspect(safe_position(ctx))}"

    # The server has the player in Security Hub Sigma and has rung the call, but the client is still
    # where it was: the call waits (the client drops a call for a zone it is not in).
    assert calls(before) == [], "the call went out before the client reached the zone"

    # The client's first report after the move is the zone it left (the server ignores it): still
    # waiting.
    client =
      TestClient.send_packet(
        client,
        :client_zone_change,
        Wire.zone_change(@elder_vault_door, @elder_vault_door)
      )

    {client, still} = TestClient.collect(client, 500)
    assert calls(still) == []

    # Then it reports Security Hub Sigma: the call goes.
    client =
      TestClient.send_packet(
        client,
        :client_zone_change,
        Wire.zone_change(@elder_vault_door, @security_hub_sigma)
      )

    {client, after_report} = TestClient.collect(client, 1_500)
    assert calls(after_report) == [@call_automated_repairs]
    TestClient.close(client)
  end

  # The CommunicatorMessages ids of the ServerCommunicatorMessages (15 bits, then check_conditions).
  defp calls(packets) do
    for {:server_communicator_message, payload} <- packets do
      {:ok, id, _reader} = PacketReader.read_bits(PacketReader.new(payload), 15)
      id
    end
  end

  defp log_in(ctx) do
    client =
      ctx.port
      |> TestClient.connect()
      |> TestClient.skip_oracle(@unchecked)
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new()
      |> PacketWriter.write_uint64(ctx.character.id)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, _} = TestClient.collect(client, 300)
    client
  end

  # The Spell4 ids of the ServerSpellStarts (unique id u32, then the spell4 id in 18 bits).
  defp spell_starts(packets) do
    for {:server_spell_start, payload} <- packets do
      {:ok, _unique_id, reader} = PacketReader.read_uint32(PacketReader.new(payload))
      {:ok, spell4_id, _reader} = PacketReader.read_bits(reader, 18)
      spell4_id
    end
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt(:math.pow(x1 - x2, 2) + :math.pow(y1 - y2, 2) + :math.pow(z1 - z2, 2))

  defp entity(ctx) do
    {:ok, entity} = Instance.get_entity({@world, 1}, EntityId.player(ctx.character.id))
    entity
  end

  defp position(ctx), do: entity(ctx).position

  defp safe_position(ctx) do
    position(ctx)
  catch
    :exit, _ -> nil
  end

  defp eventually(fun, tries \\ 100, ms \\ 100) do
    Enum.find_value(1..tries, fn _ ->
      case fun.() do
        result when result not in [nil, false] -> result
        _ -> Process.sleep(ms) && nil
      end
    end)
  end
end
