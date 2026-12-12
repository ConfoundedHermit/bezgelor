defmodule BezgelorWorld.Handler.ChairHandlerTest do
  @moduledoc """
  Sitting on a chair (ClientEntityInteractChair 0x014E, `BezgelorWorld.Handler.ChairHandler`): the
  message had no handler, so clicking a bench did nothing (224 refusals in a day on the test server).
  Creature 57195 is one of the chairs placed in the world (Creature2 activationFlags 0x200000).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Handler.EmoteHandler
  alias BezgelorWorld.Handler.ChairHandler
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @chair 57195
  @position {100.0, 0.0, 100.0}

  setup do
    world_id = 950_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}}
  end

  defp connection(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {tag, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter({world_id, instance_id} = zone, id) do
    entity = %Entity{
      guid: EntityId.player(id),
      type: :player,
      name: "P#{id}",
      level: 3,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    character = %{id: id, name: "P#{id}", race: 1, sex: 0, class: 1, level: 3, faction_id: 167}
    :ok = Instance.enter(zone, entity, character, connection(id))

    %{
      session_data: %{
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: EntityId.player(id)
      }
    }
  end

  # A unit of Creature2 `creature_id` in the zone (test template 1, given the creature id of a placed
  # chair, as the world's creature_spawns.json places it).
  defp place(zone, creature_id) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, @position)

    Instance.update_creature(zone, guid, fn c ->
      c
      |> put_in([:entity, Access.key(:creature_id)], creature_id)
      |> Map.put(:spawn_def, %{entity_type: 0})
    end)

    guid
  end

  defp interact_payload(unit, remove) do
    PacketWriter.new()
    |> PacketWriter.write_bits(unit, 32)
    |> PacketWriter.write_bits(remove, 1)
    |> PacketWriter.to_binary()
  end

  defp emote_payload(emote_id) do
    PacketWriter.new()
    |> PacketWriter.write_bits(emote_id, 14)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.write_bits(0, 1)
    |> PacketWriter.write_bits(0, 1)
    |> PacketWriter.to_binary()
  end

  # The chair messages a player's connection got: {:in_use, unit, bool} and {:chair, unit, chair}.
  defp chair_messages(tag) do
    receive do
      {^tag, :server_unit_in_use, data} ->
        r = PacketReader.new(data)
        {:ok, unit, r} = PacketReader.read_bits(r, 32)
        {:ok, in_use, _} = PacketReader.read_bit(r)
        [{:in_use, unit, in_use == 1} | chair_messages(tag)]

      {^tag, :server_unit_set_chair, data} ->
        r = PacketReader.new(data)
        {:ok, unit, r} = PacketReader.read_bits(r, 32)
        {:ok, chair, r} = PacketReader.read_bits(r, 32)
        {:ok, 0, _} = PacketReader.read_bit(r)
        [{:chair, unit, chair} | chair_messages(tag)]

      {^tag, _other, _data} ->
        chair_messages(tag)
    after
      300 -> []
    end
  end

  @tag no_client_data: :database
  test "ClientEntityInteractChair has a handler" do
    registrations = BezgelorWorld.HandlerRegistration.registrations()
    assert {:client_entity_interact_chair, ChairHandler} in registrations
  end

  test "a chair is a unit with Creature2 activationFlags 0x200000" do
    assert ChairHandler.chair?(@chair)
    refute ChairHandler.chair?(1)
    refute ChairHandler.chair?(nil)
  end

  test "clicking a chair seats the player, everyone sees it, and emote 0 stands it up", %{
    zone: zone
  } do
    chair = place(zone, @chair)
    sitter = enter(zone, 401)
    _other = enter(zone, 402)
    Process.sleep(200)
    chair_messages(401)
    chair_messages(402)

    guid = sitter.session_data.entity_guid
    assert {:ok, seated} = ChairHandler.handle(interact_payload(chair, 0), sitter)
    assert seated.session_data.chair == chair

    for tag <- [401, 402],
        do: assert(chair_messages(tag) == [{:in_use, chair, true}, {:chair, guid, chair}])

    assert {:ok, standing} = EmoteHandler.handle(emote_payload(0), seated)
    refute Map.has_key?(standing.session_data, :chair)

    for tag <- [401, 402],
        do: assert(chair_messages(tag) == [{:in_use, chair, false}, {:chair, guid, 0}])

    # Another emote does not stand anyone up twice.
    assert {:ok, _} = EmoteHandler.handle(emote_payload(0), standing)
    assert chair_messages(401) == []
  end

  test "remove stands the player up", %{zone: zone} do
    chair = place(zone, @chair)
    sitter = enter(zone, 403)
    Process.sleep(200)
    chair_messages(403)

    {:ok, seated} = ChairHandler.handle(interact_payload(chair, 0), sitter)
    chair_messages(403)
    {:ok, standing} = ChairHandler.handle(interact_payload(chair, 1), seated)

    refute Map.has_key?(standing.session_data, :chair)

    assert chair_messages(403) == [
             {:in_use, chair, false},
             {:chair, sitter.session_data.entity_guid, 0}
           ]
  end

  @tag no_client_data: :database
  test "a unit that is not a chair, or no unit at all, seats nobody", %{zone: zone} do
    not_chair = place(zone, 1)
    sitter = enter(zone, 404)
    Process.sleep(200)
    chair_messages(404)

    assert {:ok, state} = ChairHandler.handle(interact_payload(not_chair, 0), sitter)
    assert {:ok, state} = ChairHandler.handle(interact_payload(123_456, 0), state)
    refute Map.has_key?(state.session_data, :chair)
    assert chair_messages(404) == []
  end
end
