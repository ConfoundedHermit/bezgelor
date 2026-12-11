defmodule BezgelorWorld.Quest.OpeningDoorsTest do
  @moduledoc """
  The Dominion Opening Doors epilogue must be played, not credited by walking
  through its broad client quest marker. The test uses retail rows when they
  are installed and otherwise supplies only the fields the server needs.
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag :no_client_data

  alias BezgelorData.{PublicEvents, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.OpeningDoors
  alias BezgelorWorld.Sweep.Semantics
  alias BezgelorWorld.Teleporters

  @quest 8870
  @event 444
  @world 2173
  @arrival 38_712
  @lab_pad 38_959
  @chamber_pad 38_984
  @drusera_place 39_028
  @datacube_place 39_027
  @direction_marker 41_093
  @drusera 48_318
  @datacube 48_447
  @undiscovered_cube 48_448
  @player 156_301
  @other_player 156_302
  @report_position {-0.1, -152.1, -215.0}

  setup do
    fixtures()
    for id <- [@player, @other_player], do: MemoryStore.reset(id)
    on_exit(fn -> for id <- [@player, @other_player], do: MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: System.unique_integer([:positive]),
        instance: %{kind: :micro, difficulty: 0, owner: {:group, 1563}},
        scripts: [{:map, [@world], OpeningDoors, nil}]
      )

    {:ok, zone: zone}
  end

  test "the quest audit routes the final objective to the rescue script" do
    assert {:ok, %{objectives: [_, _, %{id: 15_939} = final]}} = Info.get(@quest)

    assert Semantics.route(final, %{members: %{}, effects: MapSet.new(), events: %{}}) ==
             :quest_script
  end

  test "arrival, the reported movement and leaving early do not discover the secrets", %{
    zone: zone
  } do
    assert {OpeningDoors, nil} in Registry.lookup(:map, @world)

    seed(@player)
    player = enter_lab(zone, @player, connection())
    assert_event_started()
    move(zone, player, @report_position)
    assert_pending(@player)
    refute action?(zone, {:leave_instance, player})

    assert {:ok, _entity} = Instance.leave(zone, player)
    assert_pending(@player)

    enter_lab(zone, @player, connection())
    assert_event_started()
    assert_pending(@player)
    assert script_errors(zone) == []
  end

  test "the final talk and datacube advance the episode but only the escape grants quest credit",
       %{zone: zone} do
    seed(@player)
    seed(@other_player)
    other = enter_lab(zone, @other_player, connection(other_player_relay()))
    conn = connection()
    player = enter_lab(zone, @player, conn)
    assert_event_started()

    through_pad(zone, player, conn, "in", @chamber_pad)
    assert_event_started()
    assert_objective(1756, 1)
    drusera = find_actor(zone, @drusera, @drusera_place)
    cube = find_actor(zone, @datacube, @datacube_place)

    # A packet aimed at Drusera from the other end of the room is not a real talk.
    move(zone, player, offset(position(@drusera_place), 20.0))
    Instance.entity_interact(zone, player, drusera)
    _ = Instance.info(zone)
    refute_objective(1757, 1)

    # Reaching the cube before the talk cannot advance the story.
    move(zone, player, position(@datacube_place))
    Instance.activate_unit(zone, player, cube, :plain)
    move(zone, player, position(@drusera_place))
    Instance.entity_interact(zone, player, drusera)
    assert_objective(1757, 1)
    assert_pending(@player)
    refute action?(zone, {:leave_instance, player})

    move(zone, player, position(@datacube_place))
    undiscovered = find_actor(zone, @undiscovered_cube, @datacube_place)
    Instance.activate_unit(zone, player, undiscovered, :cast, 1757)

    # With retail data this is the first-time cube's actual activation spell.
    # Without the client tables, the fixture activates the cube without a spell.
    if match?({:ok, %{spell4IdActivate00: 1817}}, Store.get_creature_full(@undiscovered_cube)) do
      r = PacketReader.new(await_packet(:server_spell_confirm_cast))
      assert {:ok, 1757, r} = PacketReader.read_uint32(r)
      assert {:ok, _server_id, r} = PacketReader.read_uint32(r)
      assert {:ok, ^undiscovered, _} = PacketReader.read_uint32(r)
    end

    assert_objective(1759, 1)
    assert_pending(@player)

    # Simply returning to the lab is not the escape and awards nothing.
    through_pad(zone, player, conn, "out", @lab_pad)
    assert_event_started()
    assert_objective(1770, 1)
    assert_pending(@player)
    assert_pending(@other_player)

    move(zone, player, position(@arrival))
    assert_action(zone, {:leave_instance, ^player}, 6_000)
    assert %{state: 2, objectives: [1, 1, 1]} = saved(@player)
    assert_pending(@other_player)
    refute action?(zone, {:leave_instance, other})

    end_packet = await_packet(:server_public_event_end)
    assert {:ok, @event, r} = PacketReader.read_bits(PacketReader.new(end_packet), 14)
    assert {:ok, 1, _} = PacketReader.read_bits(r, 32)

    {:ok, quest, r} =
      :server_quest_objective_update
      |> await_packet()
      |> PacketReader.new()
      |> PacketReader.read_bits(15)

    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, count, _} = PacketReader.read_uint32(r)
    assert {quest, index, count} == {@quest, 2, 1}

    move(zone, player, offset(position(@arrival), 10.0))
    move(zone, player, position(@arrival))
    refute_packet(:server_quest_objective_update, 100)

    assert Enum.count(actions(zone), fn {_, action} -> action == {:leave_instance, player} end) ==
             1

    assert script_errors(zone) == []
  end

  defp seed(id) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: [1, 1, 0],
      reset: nil
    })
  end

  defp enter_lab(zone, id, conn) do
    enter(zone, conn,
      id: id,
      position: position(@arrival),
      character: %{faction_id: 166, level: 24}
    )
  end

  defp other_player_relay do
    # Keep the other player's packets out of the first player's assertions.
    spawn_link(fn -> drain() end)
  end

  defp drain do
    receive do
      _ -> drain()
    end
  end

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
    :ok
  end

  defp through_pad(zone, guid, conn, direction, target) do
    assert %{position: from, to_marker: ^target, to: %{position: landing, world_zone: subzone}} =
             Teleporters.get("exo-lab-prime-genesis-chamber:#{direction}")

    move(zone, guid, offset(from, 12.0))
    move(zone, guid, from)

    assert_receive {:teleport_to,
                    %{
                      world_id: @world,
                      position: ^landing,
                      world_zone: ^subzone,
                      source: :teleporter
                    }},
                   2_000

    assert {:ok, entity, cooldowns} = Instance.transfer_out(zone, guid)

    character = %{
      id: @player,
      name: "Scripted",
      race: 1,
      sex: 0,
      class: 1,
      level: 24,
      faction_id: 166,
      login: false
    }

    assert :ok = Instance.enter(zone, %{entity | position: landing}, character, conn, cooldowns)
    Instance.zone_entered(zone, guid, subzone)
  end

  defp find_actor(zone, creature_id, location) do
    assert [%{entity: %{guid: guid}}] =
             eventually(
               fn ->
                 case creatures_of(zone, creature_id, position(location), 10.0) do
                   [] -> false
                   found -> found
                 end
               end,
               3_000
             )

    guid
  end

  defp assert_event_started do
    payload = await_packet(:server_public_event_start)
    assert {:ok, @event, _} = PacketReader.read_bits(PacketReader.new(payload), 14)
  end

  defp assert_objective(id, status, deadline \\ System.monotonic_time(:millisecond) + 3_000) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)
    payload = await_packet(:server_public_event_objective_update, left)

    unless decode_objective(payload) == {id, status}, do: assert_objective(id, status, deadline)
  end

  defp refute_objective(id, status) do
    refute Enum.any?(collect_packets(100), fn
             {:server_public_event_objective_update, data} ->
               decode_objective(data) == {id, status}

             _other ->
               false
           end)
  end

  defp decode_objective(data) do
    {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, status, _} = PacketReader.read_bits(r, 32)
    {id, status}
  end

  defp assert_pending(id), do: assert(%{state: 1, objectives: [1, 1, 0]} = saved(id))
  defp saved(id), do: get_in(MemoryStore.dump(id), [:quests, @quest])

  defp action?(zone, expected),
    do: Enum.any?(actions(zone), fn {_, action} -> action == expected end)

  defp offset({x, y, z}, dx), do: {x + dx, y, z}

  defp position(id) do
    {:ok, %{position0: x, position1: y, position2: z}} = Store.get_world_location(id)
    {x, y, z}
  end

  defp fixtures do
    fixture(:quests, @quest, %{objective0: 15_937, objective01: 15_938, objective02: 15_939})
    fixture(:quest_objectives, 15_937, %{type: 22, count: 1})
    fixture(:quest_objectives, 15_938, %{type: 17, data: 2593, count: 1, flags: 2})

    fixture(:quest_objectives, 15_939, %{
      type: 5,
      count: 1,
      flags: 2,
      worldLocationsIdIndicator00: @direction_marker
    })

    for {id, {x, y, z}, subzone, radius} <- [
          {@arrival, {0.0, -148.0, -304.0}, 2598, 3.0},
          {@lab_pad, {0.0, -144.0, 0.0}, 2596, 1.0},
          {@chamber_pad, {0.0, -750.0, -4.0}, 2633, 13.0},
          {@drusera_place, {0.0, -767.0, 244.0}, 2633, 3.0},
          {@datacube_place, {0.0, -768.0, 270.0}, 2633, 3.0},
          {@direction_marker, {0.0, -142.0, -114.0}, 2596, 300.0}
        ] do
      fixture(:world_locations, id, %{
        worldId: @world,
        worldZoneId: subzone,
        position0: x,
        position1: y,
        position2: z,
        radius: radius
      })
    end

    for id <- [@drusera, @datacube, @undiscovered_cube] do
      fixture(:creatures, id, %{})
      fixture(:creatures_full, id, %{factionId: 219, minLevel: 1, maxLevel: 1})
    end

    event_fixture()
  end

  defp event_fixture do
    if fixture(:public_events, @event, %{
         worldId: @world,
         worldZoneId: 2593,
         publicEventTypeEnum: 0,
         localizedTextIdName: 0,
         failureTimeMs: 0,
         worldLocation2Id: 0,
         publicEventIdParent: 0,
         minPlayerLevel: 0,
         publicEventFlags: 0
       }) do
      objectives = [{1755, 6, 0}, {1756, 17, 6787}, {1757, 3, 6791}, {1759, 6, 0}, {1770, 6, 0}]

      for {id, type, target} <- objectives do
        fixture(:public_event_objectives, id, %{
          publicEventId: @event,
          publicEventObjectiveTypeEnum: type,
          objectId: target,
          count: 1
        })
      end

      index = :bezgelor_index_public_event_objectives_by_event
      assert :ets.insert_new(index, {@event, Enum.map(objectives, &elem(&1, 0))})

      on_exit(fn ->
        :ets.delete(index, @event)
        :persistent_term.erase({PublicEvents, :template, @event})
      end)
    end
  end

  defp fixture(table, id, record) do
    name = String.to_existing_atom("bezgelor_data_#{table}")

    if :ets.insert_new(name, {id, Map.put(record, :id, id)}) do
      on_exit(fn -> :ets.delete(name, id) end)
      true
    else
      false
    end
  end
end
