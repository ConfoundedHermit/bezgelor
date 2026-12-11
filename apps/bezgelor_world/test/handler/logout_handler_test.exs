defmodule BezgelorWorld.Handler.LogoutHandlerTest do
  @moduledoc """
  Logging out to character select keeps the connection open, so the player must
  leave the world there: otherwise creature movement keeps reaching a client
  that has unloaded the world ("Unhandled network message ... #1592").
  """
  # Uses the application's zone instances and CreatureViewers.
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{Connection, CreatureView, PacketWriter}
  alias BezgelorProtocol.Handler.{LogoutConfirmHandler, LogoutHandler}
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}
  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  @creature 0x4FF0_0001

  setup do
    world_id = 940_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, world_id: world_id}
  end

  defp logout_request(initiated) do
    PacketWriter.new() |> PacketWriter.write_bits(initiated, 1) |> PacketWriter.to_binary()
  end

  # A world connection whose player is in the zone and can see a creature.
  # The test process stands in for the connection process.
  defp in_world(world_id) do
    guid = EntityId.player(91)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: "Leaver",
      level: 1,
      position: {1.0, 2.0, 3.0},
      rotation: {0.0, 0.0, 0.0}
    }

    :ok =
      Instance.enter({world_id, 1}, entity, %{id: 91, class: 1, level: 1, faction_id: 166}, self())

    CreatureViewers.add(@creature, self())
    BezgelorWorld.WorldManager.register_session(91, 91, "Leaver", self())

    %Connection{
      connection_type: :world,
      session_data: %{
        account_id: 91,
        entity_guid: guid,
        entity: entity,
        world_id: world_id,
        instance_id: 1,
        visible_creatures: MapSet.new([@creature]),
        last_view_sync: {{1.0, 2.0, 3.0}, 0}
      }
    }
  end

  test "logging out leaves the world: zone, creature views and session world state",
       %{world_id: world_id} do
    state = in_world(world_id)
    assert Instance.player_count({world_id, 1}) == 1

    # The request starts the client's countdown; the player is still in the world.
    assert {:reply_world_encrypted, :server_logout_update, update, state} =
             LogoutHandler.handle(logout_request(1), state)

    assert <<30_000::little-32, _::binary>> = update
    assert byte_size(update) == 285
    assert Instance.player_count({world_id, 1}) == 1

    # A confirm before the countdown's end is kept, not carried out.
    assert {:ok, state} = LogoutConfirmHandler.handle(<<>>, state)
    assert Instance.player_count({world_id, 1}) == 1

    # The client confirms once its countdown ran out: the player leaves the world.
    state = put_in(state.session_data.logout.due, System.monotonic_time(:millisecond))
    assert {:reply_world_encrypted, :server_logout, _payload, state} =
             LogoutConfirmHandler.handle(<<>>, state)

    assert Instance.player_count({world_id, 1}) == 0
    refute self() in CreatureViewers.viewers(@creature)
    # `unregister_session/2` is a cast: the session table is emptied a moment after the reply, so
    # the test waits for it as the e2e sessions do (`wire_replay_session_test`).
    :ok = wait_until(fn -> BezgelorWorld.WorldManager.get_session(91) == nil end)

    for key <- [:entity_guid, :entity, :world_id, :instance_id, :visible_creatures],
        do: refute(Map.has_key?(state.session_data, key))

    # A late movement packet can't re-register creature views.
    assert CreatureView.maybe_sync(state) == state
    assert state.session_data.account_id == 91
  end

  test "leave_world is a no-op outside the world" do
    state = %Connection{connection_type: :world, session_data: %{account_id: 1}}
    assert Connection.leave_world(state) == state
  end

  test "a cancelled logout keeps the player in the world", %{world_id: world_id} do
    state = in_world(world_id)

    {:reply_world_encrypted, :server_logout_update, _, state} = LogoutHandler.handle(logout_request(1), state)
    %{token: token} = state.session_data.logout

    # No reply: the stock client answers one with another cancel.
    assert {:ok, state} = LogoutHandler.handle(logout_request(0), state)

    # A confirm without a pending request does nothing, nor does a kept one that was cancelled.
    assert {:ok, ^state} = LogoutConfirmHandler.handle(<<>>, state)
    assert {:ok, ^state} = LogoutConfirmHandler.due(token, state)
    assert Instance.player_count({world_id, 1}) == 1
    assert self() in CreatureViewers.viewers(@creature)
    assert BezgelorWorld.WorldManager.get_session(91) != nil
    CreatureViewers.remove_all(self())
    BezgelorWorld.WorldManager.unregister_session(91)
  end
end
