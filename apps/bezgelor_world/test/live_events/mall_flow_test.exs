defmodule BezgelorWorld.LiveEvents.MallFlowTest do
  @moduledoc """
  An Exile in Thayd through the real handlers: Winterfest switched on puts the teleporter up,
  using it goes into the player's own mall, the mall's exit comes back out, and closing the event
  sends whoever is inside home. The test process is the player's connection.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Instances, LiveEvents}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @mall 3094
  @thayd 51
  # WorldLocation2 49203, where the Thayd teleporter stands.
  @pad {3717.8, -834.3, -1650.9}

  setup do
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}
    Application.put_env(:bezgelor_world, :live_events, [])
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)

    {:ok, account} =
      Accounts.create_account("mall#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "MallRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {x, y, z} = @pad

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Malltester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        level: 20,
        world_id: @thayd,
        world_zone_id: 4408,
        location_x: x + 1.0,
        location_y: y,
        location_z: z
      })

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :live_event_calendar_on)
      {scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_events, scheduled)
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)

      for {world, id} <- Enum.map(Instances.list(), & &1.key) ++ [{@thayd, 1}] do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    # Thayd's world is the whole continent: let its zone load before anyone enters it.
    {:ok, pid} = InstanceSupervisor.start_instance(@thayd, 1, %{id: @thayd, name: "Alizar"})
    :sys.get_state(pid, 120_000)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, character: character, state: state}
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    enter_world(state)
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(packets)
    _ = Manager.call(:list)
    state
  end

  defp creatures(key) do
    pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key)
    :sys.get_state(pid).zone_creatures.creatures
  end

  defp unit(key, creature_id),
    do:
      Enum.find_value(creatures(key), fn {guid, c} ->
        c.entity.creature_id == creature_id && guid
      end)

  # The packets and messages this connection has had since the last call.
  defp mailbox(acc \\ []) do
    receive do
      message -> mailbox([message | acc])
    after
      100 -> Enum.reverse(acc)
    end
  end

  # ServerPublicEventTriggerUiUpdates sent to us: {public event id, start}.
  defp updates(messages) do
    for {:"$gen_cast",
         {:send_packet, :server_public_event_trigger_ui_updates,
          <<id::little-32, start, _::binary>>}} <-
          messages,
        do: {id, Bitwise.band(start, 1) == 1}
  end

  test "switch on, teleport in, walk out, and be sent home when it closes", %{
    character: character,
    state: state
  } do
    state = log_in(state, character)
    assert unit({@thayd, 1}, 68_654) == nil
    assert updates(mailbox()) == []

    # Switched on with the player standing there: the teleporter and Papa Phineas appear, the
    # client is shown them and the event.
    :ok = LiveEvents.override("winterfest", :on)
    wait_until(fn -> unit({@thayd, 1}, 68_654) != nil end)
    assert unit({@thayd, 1}, 68_652) != nil
    teleporter = unit({@thayd, 1}, 68_654)
    messages = mailbox()
    assert updates(messages) == [{671, true}]
    notification = {:remember_creature, teleporter}
    assert notification in messages
    {:noreply, state} = Connection.handle_info(notification, state)
    assert MapSet.member?(state.session_data.visible_creatures, teleporter)

    {packets, state} = Instances.portal_interact(state, teleporter)
    assert state.session_data[:pending_teleport], "portal refused: #{inspect(packets)}"
    state = enter_world(state)
    {@mall, instance_id} = key = state.session_data.zone_key
    assert instance_id > 1
    assert [%{key: ^key, kind: :expedition, owner: {:solo, _}}] = Instances.list()
    {:ok, entity} = Instance.get_entity(key, EntityId.player(character.id))
    assert_in_delta elem(entity.position, 0), 594.6, 0.1

    # The exit portal stands 20 m from the start: walk up to it and use it.
    exit_unit = unit(key, 68_926)
    at = creatures(key)[exit_unit].entity.position
    # Out of reach from the start, as a player there is.
    {_, far} = Instances.portal_interact(state, exit_unit)
    refute far.session_data[:pending_teleport]
    state = put_in(state.session_data.entity.position, at)
    {_packets, state} = Instances.portal_interact(state, exit_unit)
    state = enter_world(state)
    assert state.session_data.zone_key == {@thayd, 1}
    {:ok, back} = Instance.get_entity({@thayd, 1}, EntityId.player(character.id))
    assert_in_delta elem(back.position, 2), elem(@pad, 2), 0.1

    # Back in, then the event closes: the connection is told to leave the instance.
    {_packets, state} = Instances.teleport_in(state, @mall, %{})
    state = enter_world(state)
    assert {@mall, _} = state.session_data.zone_key
    mailbox()
    :ok = LiveEvents.override("winterfest", :off)
    messages = mailbox()
    assert updates(messages) == [{671, false}]
    assert [leave] = for({:run, _from, _ref, fun} <- messages, do: fun)
    {:ok, _packets, state} = leave.(state)
    state = enter_world(state)

    wait_until(fn -> unit({@thayd, 1}, 68_654) == nil end)
    assert {_packets, refused} = Instances.teleport_in(state, @mall, %{})
    refute refused.session_data[:pending_teleport]
  end

  # The same night as the calendar sees it: Winterfest is open on 1 January, the player is inside
  # the mall, the clock passes midnight Pacific (08:00 UTC on the 2nd) and the connection is told to
  # leave, the teleporter goes and the mall refuses the way in.
  test "the calendar closes the mall after 1 January and sends whoever is inside home", %{
    character: character,
    state: state
  } do
    {:ok, clock} = Agent.start_link(fn -> ~U[2027-01-02 07:58:00Z] end)

    {:ok, calendar} =
      BezgelorWorld.LiveEvents.Calendar.start_link(
        name: nil,
        interval_ms: 600_000,
        clock: fn -> Agent.get(clock, & &1) end
      )

    on_exit(fn -> if Process.alive?(calendar), do: GenServer.stop(calendar) end)
    :sys.get_state(calendar)
    assert LiveEvents.active?("winterfest")

    state = log_in(state, character)
    wait_until(fn -> unit({@thayd, 1}, 68_654) != nil end)

    {_packets, state} = Instances.teleport_in(state, @mall, %{})
    state = enter_world(state)
    assert {@mall, _} = state.session_data.zone_key
    mailbox()

    # 23:59:59 Pacific: still open.
    Agent.update(clock, fn _ -> ~U[2027-01-02 07:59:59Z] end)
    send(calendar, :check)
    :sys.get_state(calendar)
    assert LiveEvents.active?("winterfest")
    assert [] = for({:run, _from, _ref, fun} <- mailbox(), do: fun)

    # Midnight: closed, the player is sent out.
    Agent.update(clock, fn _ -> ~U[2027-01-02 08:00:00Z] end)
    send(calendar, :check)
    :sys.get_state(calendar)
    refute LiveEvents.active?("winterfest")
    messages = mailbox()
    assert updates(messages) == [{671, false}]
    assert [leave] = for({:run, _from, _ref, fun} <- messages, do: fun)
    {:ok, _packets, state} = leave.(state)
    state = enter_world(state)
    assert state.session_data.zone_key == {@thayd, 1}

    wait_until(fn -> unit({@thayd, 1}, 68_654) == nil end)
    assert {_packets, refused} = Instances.teleport_in(state, @mall, %{})
    refute refused.session_data[:pending_teleport]
  end
end
