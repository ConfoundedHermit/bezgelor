defmodule BezgelorProtocol.Connection do
  @compile {:no_warn_undefined,
            [
              BezgelorWorld.WorldManager,
              BezgelorWorld.VisibilityBroadcaster,
              BezgelorWorld.Progress,
              BezgelorWorld.Social.Presence,
              BezgelorWorld.Guild.Manager,
              BezgelorWorld.Zone.Instance,
              BezgelorWorld.Instances,
              BezgelorWorld.RapidTransport
            ]}

  @moduledoc """
  GenServer handling a single client TCP connection.

  ## Overview

  Each connected client gets a dedicated Connection process that:
  - Receives data from the socket
  - Assembles packets from the data stream
  - Decrypts packets when encryption is enabled
  - Dispatches packets to handlers
  - Encrypts and sends outgoing packets

  ## Connection Types

  - `:auth` - Auth server connection (sends ConnectionType=3)
  - `:world` - World server connection (sends ConnectionType=11)

  ## State Machine

  1. `connected` - Initial state, sends ServerHello
  2. `authenticating` - Awaiting client authentication
  3. `authenticated` - Client is authenticated
  4. `disconnected` - Connection closed

  ## Ranch Protocol

  This module implements the Ranch protocol behaviour for TCP connections.
  """

  use GenServer
  require Logger

  alias BezgelorProtocol.{ConnectionLimits, Framing, HeldCalls, Opcode, PacketStats, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerForceKick
  alias BezgelorCrypto.PacketCrypt
  alias BezgelorDb.Characters

  @behaviour :ranch_protocol

  # ServerHello packet protocol constants (WildStar specific)
  @auth_version 16042
  @default_realm_group_id 21
  @auth_message 0x97998A0
  @connection_type_world 11
  @connection_type_auth 3
  # What the client accepts of a message that has no entry in its size table (most have none)
  @client_default_message_limit 131_070
  @ability_entry_timeout_ms :timer.minutes(3)

  defstruct [
    :socket,
    :transport,
    :connection_type,
    :buffer,
    :encryption,
    :state,
    :session_data,
    :quest_persist_timer,
    # When data last arrived (monotonic ms), for the idle timeout.
    :last_recv_at
  ]

  @type connection_type :: :auth | :world
  @type connection_state :: :connected | :authenticating | :authenticated | :disconnected

  @type t :: %__MODULE__{
          socket: :inet.socket(),
          transport: module(),
          connection_type: connection_type(),
          buffer: binary(),
          encryption: PacketCrypt.t() | nil,
          state: connection_state(),
          session_data: map()
        }

  # Ranch protocol callback
  @impl :ranch_protocol
  def start_link(ref, transport, opts) do
    pid = :proc_lib.spawn_link(__MODULE__, :ranch_init, [{ref, transport, opts}])
    {:ok, pid}
  end

  # GenServer init - not used since we use Ranch's spawn_link pattern
  @impl GenServer
  def init(_), do: {:stop, :not_used}

  @doc false
  def ranch_init({ref, transport, opts}) do
    ConnectionLimits.set_heap_ceiling(:game)
    {:ok, socket} = :ranch.handshake(ref)
    connection_type = Keyword.get(opts, :connection_type, :auth)

    # A peer that connects and closes at once (a port probe, a client giving
    # up) leaves nothing to serve: setopts/peername return {:error, :einval}.
    # Exit quietly instead of crashing (it was logged every 30 s).
    # One address may hold only so many connections at once (ConnectionLimits, max_per_ip):
    # one more is closed before it is served.
    with :ok <- transport.setopts(socket, [{:active, :once}]),
         {:ok, {client_ip, client_port}} <- :inet.peername(socket),
         :ok <- ConnectionLimits.acquire(:game, ref, client_ip) do
      start_session(socket, transport, connection_type, client_ip, client_port)
    else
      {:error, :too_many_connections} ->
        Logger.info("[#{server_name(connection_type)}] Connection refused: too many from one address")
        transport.close(socket)
        :ok

      {:error, reason} ->
        Logger.debug("[#{server_name(connection_type)}] Connection closed before setup: #{inspect(reason)}")
        transport.close(socket)
        :ok
    end
  end

  defp start_session(socket, transport, connection_type, client_ip, client_port) do
    client_addr = "#{:inet.ntoa(client_ip)}:#{client_port}"

    # A clean stop of the server shuts the listener's connections down: trapping
    # the exit runs terminate/2, which logs the player out (position, quests and
    # the queued writes) while the zones and the database are still up.
    Process.flag(:trap_exit, true)

    # Set connection ID for log tracing across sessions
    conn_id = generate_conn_id(client_port)
    Logger.metadata(conn_id: conn_id)

    Logger.info("[#{server_name(connection_type)}] New connection from #{client_addr}")
    Bezgelor.Events.emit(:session_connected, %{server: connection_type, ip: client_ip, conn_id: conn_id})

    state = %__MODULE__{
      socket: socket,
      transport: transport,
      connection_type: connection_type,
      buffer: <<>>,
      encryption: nil,
      state: :connected,
      last_recv_at: System.monotonic_time(:millisecond),
      session_data: %{
        active_quests: %{},
        completed_quest_ids: MapSet.new(),
        quest_dirty: false,
        client_addr: client_addr,
        client_ip: client_ip
      }
    }

    # Initialize encryption with auth build key
    auth_key = PacketCrypt.key_from_auth_build()
    encryption = PacketCrypt.new(auth_key)
    state = %{state | encryption: encryption}

    # Send ServerHello
    state = send_server_hello(state)

    # A connection must authenticate in time and may not stay silent (ConnectionLimits).
    Process.send_after(self(), :auth_deadline, ConnectionLimits.get(:game, :auth_deadline_ms))
    idle_ms = ConnectionLimits.get(:game, :idle_timeout_ms)
    Process.send_after(self(), {:idle_check, idle_ms}, idle_ms)

    :gen_server.enter_loop(__MODULE__, [], state)
  end

  @impl GenServer
  def handle_info({:tcp, socket, data}, %{socket: socket, buffer: buffer} = state) do
    # Re-enable active mode
    state.transport.setopts(socket, [{:active, :once}])

    # Append to buffer and parse packets
    new_buffer = buffer <> data
    state = %{state | buffer: new_buffer, last_recv_at: System.monotonic_time(:millisecond)}

    case check_buffer_size(state) |> process_buffer() do
      {:ok, state} ->
        {:noreply, state}

      {:error, reason} ->
        Logger.warning("Packet processing error: #{inspect(reason)}")
        {:stop, :normal, disconnect_reason(state, :packet_error)}
    end
  end

  def handle_info({:tcp_closed, socket}, %{socket: socket} = state) do
    Logger.debug(
      "[#{server_name(state.connection_type)}] Connection closed by client (#{state.session_data[:client_addr]})"
    )

    {:stop, :normal, disconnect_reason(%{state | state: :disconnected}, :closed)}
  end

  def handle_info({:tcp_error, socket, reason}, %{socket: socket} = state) do
    Logger.warning(
      "[#{server_name(state.connection_type)}] TCP error: #{inspect(reason)} (#{state.session_data[:client_addr]})"
    )

    {:stop, :normal, disconnect_reason(%{state | state: :disconnected}, :tcp_error)}
  end

  # The realm and world handlers set the account once the client has authenticated; the client
  # sends its hello as soon as it connects.
  def handle_info(:auth_deadline, state) do
    if state.session_data[:account_id] do
      {:noreply, state}
    else
      Logger.info(
        "[#{server_name(state.connection_type)}] Closing: not authenticated in time (#{state.session_data[:client_addr]})"
      )

      {:stop, :normal, disconnect_reason(state, :auth_timeout)}
    end
  end

  # Nothing has arrived for the idle timeout: the client is gone (it pings while connected,
  # and sends a keep-alive every 60 s at the select screens). Otherwise check again when the
  # timeout would next run out.
  def handle_info({:idle_check, idle_ms}, state) do
    silent_ms = System.monotonic_time(:millisecond) - state.last_recv_at

    if silent_ms >= idle_ms do
      Logger.info(
        "[#{server_name(state.connection_type)}] Closing: nothing received for #{div(silent_ms, 1000)} s (#{state.session_data[:client_addr]})"
      )

      {:stop, :normal, disconnect_reason(state, :idle_timeout)}
    else
      Process.send_after(self(), {:idle_check, idle_ms}, idle_ms - silent_ms)
      {:noreply, state}
    end
  end

  def handle_info(
        {:timeout, timer, :ability_entry},
        %{session_data: %{ability_entry: %{timer: timer}}} = state
      ) do
    state = abandon_ability_entry(state)
    {:stop, :normal, disconnect_reason(%{state | state: :disconnected}, :ability_entry_timeout)}
  end

  def handle_info({:timeout, _timer, :ability_entry}, state), do: {:noreply, state}

  # Handle packets sent as structs (from handlers)
  def handle_info({:send_packet, packet}, state) when is_struct(packet) do
    {:noreply, deliver_packet(state, packet)}
  end

  # Raw packets sent as plain messages; same path as the send_packet/3 cast.
  def handle_info({:send_packet, opcode, payload}, state) when is_binary(payload) do
    handle_cast({:send_packet, opcode, payload}, state)
  end

  # A sustained flood over the rate limits (BezgelorProtocol.RateLimit, :reject mode):
  # stop normally, so terminate/2 runs the logout path.
  def handle_info({:disconnect, :packet_flood}, state) do
    Logger.warning(
      "[#{server_name(state.connection_type)}] Disconnecting client: packet flood (#{state.session_data[:client_addr]})"
    )

    state = say_why(state, :packet_flood)
    {:stop, :normal, disconnect_reason(state, :packet_flood)}
  end

  # Admin kick/ban from the portal: stop normally so terminate/2 runs the logout
  # path (quest/position persistence, despawn, session cleanup).
  def handle_info({:disconnect, reason}, state) do
    Logger.info(
      "[#{server_name(state.connection_type)}] Disconnecting client: #{inspect(reason)}"
    )

    state = say_why(state, reason)
    {:stop, :normal, disconnect_reason(state, :kick)}
  end

  # The zone removed a creature from this player's view (a corpse despawned)
  # or introduced one (a respawn): keep the visible set the creature view
  # syncs against in step.
  def handle_info({:forget_creature, guid}, state) do
    {:noreply,
     update_in(state.session_data[:visible_creatures], &MapSet.delete(&1 || MapSet.new(), guid))}
  end

  # The zone hid a unit this player has used up (a quest object that served every
  # objective that could use it): it was destroyed on the client, and the view sync
  # must not bring it back (`CreatureView.sync`). Cleared on a zone change.
  def handle_info({:hide_creature, guid}, state) do
    session =
      state.session_data
      |> update_in([:visible_creatures], &MapSet.delete(&1 || MapSet.new(), guid))
      |> update_in([:hidden_creatures], &MapSet.put(&1 || MapSet.new(), guid))

    {:noreply, %{state | session_data: session}}
  end

  # The unit is of use to this player again (a quest taken again, a path mission, its
  # next life): the view sync may bring it back.
  def handle_info({:unhide_creature, guid}, state) do
    {:noreply, update_in(state.session_data[:hidden_creatures], &MapSet.delete(&1 || MapSet.new(), guid))}
  end

  def handle_info({:remember_creature, guid}, state) do
    {:noreply,
     update_in(state.session_data[:visible_creatures], &MapSet.put(&1 || MapSet.new(), guid))}
  end

  # The unit this player's movement controls (a dead player's ghost, or its
  # mount), or nil for its own; set by the zone instance (NexusForever
  # Player.SetControl).
  # The movement check takes the next position as it comes (the unit moved: a ghost
  # at the body, the body at the ghost, a mount; BezgelorProtocol.MovementCheck).
  def handle_info({:control_unit, guid}, state) do
    session = state.session_data |> Map.put(:control_guid, guid) |> Map.delete(:mount_guid)
    {:noreply, BezgelorProtocol.MovementCheck.control_changed(%{state | session_data: session})}
  end

  def handle_info({:control_unit, guid, :mount}, state) do
    session = state.session_data |> Map.put(:control_guid, guid) |> Map.put(:mount_guid, guid)
    {:noreply, BezgelorProtocol.MovementCheck.control_changed(%{state | session_data: session})}
  end

  # The zone changed the player's MoveSpeedMultiplier or MountSpeedMultiplier (an
  # aura): the speed the movement check allows (BezgelorProtocol.MovementCheck).
  def handle_info({:speed_property, property, value}, state) do
    {:noreply, BezgelorProtocol.MovementCheck.speed_property(state, property, value)}
  end

  # The periodic save of time played (BezgelorProtocol.PlayedTime).
  def handle_info({:save_played, token}, state),
    do: {:noreply, %{state | session_data: BezgelorProtocol.PlayedTime.tick(state.session_data, token)}}

  # A logout confirmed before its countdown ended (Handler.LogoutConfirmHandler).
  def handle_info({:logout_due, token}, state) do
    case BezgelorProtocol.Handler.LogoutConfirmHandler.due(token, state) do
      {:reply_world_encrypted, opcode, payload, new_state} ->
        do_send_encrypted_world_packet(new_state, opcode, payload)
        {:noreply, new_state}

      {:ok, state} ->
        {:noreply, state}
    end
  end

  # The zone accepted the player's ClientDash (the cast started): its distance is allowed
  # (BezgelorProtocol.MovementCheck.dashed/1). A refused dash sends nothing.
  def handle_info({:dash_granted}, state) do
    {:noreply, BezgelorProtocol.MovementCheck.dashed(state)}
  end

  # The zone moved the player itself (a ForcedMove: Gate's blink, a knockback): the
  # connection's copy of the position follows, so the movement check measures the
  # client's next position from there.
  def handle_info({:server_moved, position}, state) do
    state =
      if state.session_data[:entity],
        do: BezgelorProtocol.Handler.MovementHandler.apply_movement(state, position, nil),
        else: state

    {:noreply, state}
  end

  # The zone carried the player somewhere itself (a script's push: a launcher, an ejector, a
  # transfer between rooms): the player's own client only follows a position while the server
  # holds the unit's control (BezgelorProtocol.Teleport.carried/3).
  def handle_info({:server_carried, position, opts}, state) do
    {packets, state} = BezgelorProtocol.Teleport.carried(state, position, opts)

    # A carry that flies lands when its time is over.
    with %{ms: ms} <- state.session_data[:carry_flight],
         do: Process.send_after(self(), {:server_carry_landed}, round(ms))

    state =
      Enum.reduce(packets, state, fn {opcode, payload}, acc ->
        do_send_encrypted_world_packet(acc, opcode, payload)
      end)

    {:noreply, state}
  end

  def handle_info({:server_carry_landed}, state) do
    {packets, state} = BezgelorProtocol.Teleport.landed(state)

    state =
      Enum.reduce(packets, state, fn {opcode, payload}, acc ->
        do_send_encrypted_world_packet(acc, opcode, payload)
      end)

    {:noreply, state}
  end

  # A portal can rebuild the ability inventory before the outgoing zone's
  # messages reach this mailbox. Discard both its slots and its packets.
  def handle_info(
        {:ability_slots_changed, ref, slots, packets},
        %{session_data: %{map_entry_ref: ref}} = state
      )
      when is_reference(ref) do
    state = if is_nil(slots), do: state, else: put_in(state.session_data[:abilities], slots)
    {:noreply, Enum.reduce(packets, state, fn {opcode, payload}, acc -> deliver(acc, opcode, payload) end)}
  end

  def handle_info({:ability_slots_changed, _ref, _slots, _packets}, state), do: {:noreply, state}

  # The player levelled up in play (the zone's experience): the session's character, loaded at
  # world entry, takes the new level, which the instance portals check
  # (BezgelorWorld.Instances.portal_interact/2).
  def handle_info({:level_changed, level}, state) do
    case state.session_data[:character] do
      %{} = character ->
        {:noreply, put_in(state.session_data[:character], Map.put(character, :level, level))}

      _ ->
        {:noreply, state}
    end
  end

  # Mount spells unlocked in play: their Ability slots follow the ones sent at
  # entry (AbilityPackets.mount_slot/1).
  def handle_info({:mounts_added, spell4_base_ids}, state) do
    {:noreply,
     update_in(state.session_data[:mount_abilities], &((&1 || []) ++ spell4_base_ids))}
  end

  # The zone summoned or dismissed the player's vanity pet: remember the creature
  # so a teleport can summon it again in the new map (NexusForever PendingTeleport.VanityPetId).
  def handle_info({:vanity_pet, creature_id}, state) do
    {:noreply, put_in(state.session_data[:vanity_pet], creature_id)}
  end

  # Teleport requested by the player's zone instance (a spell's Teleport or
  # RapidTransport effect): NexusForever Player.TeleportTo, see BezgelorProtocol.Teleport.
  #
  # A quest step's move waits until the client is in after the teleport before it
  # (BezgelorProtocol.Teleport.wait_ms/1): it comes back here as the same message. One that
  # waited for a character the connection no longer plays is dropped.
  def handle_info({:teleport_to, %{source: :objective} = location}, state) do
    character_id = state.session_data[:character_id]
    wait = BezgelorProtocol.Teleport.wait_ms(state.session_data)

    cond do
      Map.get(location, :for_character, character_id) != character_id ->
        {:noreply, state}

      wait > 0 ->
        Process.send_after(self(), {:teleport_to, Map.put(location, :for_character, character_id)}, wait)
        {:noreply, state}

      true ->
        teleport(location, state)
    end
  end

  def handle_info({:teleport_to, location}, state), do: teleport(location, state)

  # The player stepped into an instance portal the client offers no click for
  # (BezgelorWorld.Zone.PortalPads): used as a ClientEntityInteract on it would be.
  def handle_info({:use_portal, unit_id}, state) do
    {packets, state} = BezgelorWorld.Instances.portal_interact(state, unit_id)

    state =
      Enum.reduce(packets, state, fn {opcode, payload}, acc ->
        do_send_encrypted_world_packet(acc, opcode, payload)
      end)

    {:noreply, state}
  end

  # The player boarded a quest vehicle with a route (BezgelorWorld.VehicleRoutes): the zone
  # asks for its flight, flown as a taxi's (BezgelorProtocol.TaxiFlight). Already flying: nothing.
  def handle_info({:vehicle_route, flight}, state) do
    {packets, state} =
      if BezgelorProtocol.TaxiFlight.flying?(state.session_data),
        do: {[], state},
        else: BezgelorProtocol.TaxiFlight.start(state, flight)

    state =
      Enum.reduce(packets, state, fn {opcode, payload}, acc ->
        do_send_encrypted_world_packet(acc, opcode, payload)
      end)

    {:noreply, state}
  end

  # A taxi flight's timers (hop end, position tick): see BezgelorProtocol.TaxiFlight.
  def handle_info({:taxi_flight, _ref, _event} = msg, state) do
    {packets, state} = BezgelorProtocol.TaxiFlight.handle(msg, state)

    state =
      Enum.reduce(packets, state, fn {opcode, payload}, acc ->
        do_send_encrypted_world_packet(acc, opcode, payload)
      end)

    {:noreply, state}
  end

  # Work that must happen in this player's own process, serialised with the
  # player's own messages (admin actions on an online character from the
  # portal: the bank, repairs, the bind point). `fun` gets the connection state
  # and returns `{result, packets, state}` with `packets` as `{opcode, payload}`
  # to send; the caller gets `{ref, result}` back. A crash in `fun` is reported
  # to the caller and never takes the connection down.
  def handle_info({:run, from, ref, fun}, state) when is_function(fun, 1) do
    {reply, state} =
      try do
        {result, packets, state} = fun.(state)

        state =
          Enum.reduce(packets, state, fn {opcode, payload}, acc ->
            do_send_encrypted_world_packet(acc, opcode, payload)
          end)

        {result, state}
      rescue
        error ->
          Logger.warning("[Connection] run failed: #{Exception.message(error)}")
          {{:error, Exception.message(error)}, state}
      end

    send(from, {ref, reply})
    {:noreply, state}
  end

  # Exits trapped (start_session/5): a linked process (the socket's port) ending
  # normally is nothing; one that crashed ends the connection, through the logout.
  # The listener's shutdown is the parent's exit, which runs terminate/2 directly.
  def handle_info({:EXIT, _from, :normal}, state), do: {:noreply, state}

  def handle_info({:EXIT, _from, reason}, state) do
    Logger.warning(
      "[#{server_name(state.connection_type)}] Linked process exited: #{inspect(reason, limit: 5)}"
    )

    {:stop, :normal, disconnect_reason(state, :linked_exit)}
  end

  # The communicator calls held after an in-world teleport go once the hold has run out
  # (BezgelorProtocol.HeldCalls); a later teleport may have extended it.
  def handle_info(:release_held_calls, state) do
    case HeldCalls.timer(state.session_data) do
      {:later, ms} ->
        Process.send_after(self(), :release_held_calls, ms)
        {:noreply, state}

      {calls, session} ->
        state = %{state | session_data: session}
        {:noreply, Enum.reduce(calls, state, fn {op, payload}, acc -> deliver(acc, op, payload) end)}
    end
  end

  # Never let an unexpected message crash the player's connection.
  def handle_info(msg, state) do
    Logger.warning(
      "[#{server_name(state.connection_type)}] Unhandled message: #{inspect(msg, limit: 10)}"
    )

    {:noreply, state}
  end

  # A world connection the server ends on purpose tells the client why first (ServerForceKick),
  # so the player sees the reason instead of a lost connection. The message is sent before the
  # connection stops, so it reaches the client ahead of the close (that the client shows it
  # rather than its lost-connection text is not yet confirmed in game).
  defp say_why(%{connection_type: :world} = state, reason) do
    deliver_packet(state, %ServerForceKick{reason: ServerForceKick.for_disconnect(reason)})
  end

  defp say_why(state, _reason), do: state

  # Public API

  @doc "Send a packet to the client."
  @spec send_packet(pid(), atom(), binary()) :: :ok
  def send_packet(pid, opcode, payload) do
    GenServer.cast(pid, {:send_packet, opcode, payload})
  end

  @doc "Publish ability slots and their packets together for one map entry."
  @spec update_ability_slots(pid(), reference() | nil, list() | nil, [{atom(), binary()}]) :: :ok
  def update_ability_slots(pid, ref, slots, packets) do
    send(pid, {:ability_slots_changed, ref, slots, packets})
    :ok
  end

  @impl GenServer
  def handle_cast({:send_packet, opcode, payload}, state) do
    if stale_creature_command?(opcode, payload, state) do
      {:noreply, state}
    else
      # A communicator call just after an in-world teleport waits for the client to reach the zone
      # (BezgelorProtocol.HeldCalls).
      case HeldCalls.hold(state.session_data, opcode, payload) do
        {:hold, session, first?} ->
          if first?, do: Process.send_after(self(), :release_held_calls, HeldCalls.hold_ms())
          {:noreply, %{state | session_data: session}}

        :send ->
          {:noreply, deliver(state, opcode, payload)}
      end
    end
  end

  # Movement for a creature this client was not sent (or no longer has: destroyed when it left view)
  # is dropped: the creature AI can look up its viewers just before a view sync removes this
  # connection, and the client fails the message for an unknown unit ("unknown <unit id>", then
  # "Invalid or foreign Message Id"). No visible set (a teleport dropped it until the destination's
  # view is sent, or the world was left) means no creature was sent: those are dropped too.
  defp stale_creature_command?(:server_entity_command, <<guid::little-32, _::bitstring>>, %{
         connection_type: :world,
         session_data: session_data
       }) do
    BezgelorCore.EntityId.creature?(guid) and
      not MapSet.member?(session_data[:visible_creatures] || MapSet.new(), guid)
  end

  defp stale_creature_command?(_opcode, _payload, _state), do: false

  # Private functions

  defp send_server_hello(state) do
    # Build ServerHello packet matching NexusForever's format exactly.
    # IMPORTANT: NexusForever writes ALL values as continuous bits with NO byte alignment.
    # After writing ConnectionType (5 bits), AuthMessage continues from bit 5, not a new byte.
    connection_type_value =
      if state.connection_type == :world, do: @connection_type_world, else: @connection_type_auth

    # Write all fields as bits to match NexusForever's GamePacketWriter behavior
    writer =
      PacketWriter.new()
      |> PacketWriter.write_bits(@auth_version, 32)
      |> PacketWriter.write_bits(BezgelorCore.Realm.id(), 32)
      |> PacketWriter.write_bits(@default_realm_group_id, 32)
      # RealmGroupEnum (unused)
      |> PacketWriter.write_bits(0, 32)
      # StartupTime (unused)
      |> PacketWriter.write_bits(0, 64)
      # ListenPort (unused)
      |> PacketWriter.write_bits(0, 16)
      |> PacketWriter.write_bits(connection_type_value, 5)
      |> PacketWriter.write_bits(@auth_message, 32)
      # ProcessId (unused)
      |> PacketWriter.write_bits(0, 32)
      # ProcessCreationTime (unused)
      |> PacketWriter.write_bits(0, 64)
      # Unused
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.flush_bits()

    payload = PacketWriter.to_binary(writer)

    # World: ServerRealmEncrypted (auth build key); auth/realm: plain.
    deliver(state, :server_hello, payload)
  end

  # The one outbound path for game messages. On the world connection every
  # message, ServerHello included, goes inside the encrypted ServerRealmEncrypted
  # wrapper - the client rejects anything else ("message from [id] without
  # wrapper", WildStar64+0x150cc). Auth/realm connections send plain frames.
  # The one exception is the pong, which answer_ping/2 sends bare.
  defp deliver(%{connection_type: :world} = state, opcode, payload),
    do: do_send_encrypted_world_packet(state, opcode, payload)

  defp deliver(state, opcode, payload), do: do_send_packet(state, opcode, payload)

  # Encode a packet struct and deliver it.
  defp deliver_packet(state, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    deliver(state, module.opcode(), PacketWriter.to_binary(writer))
  end

  # Handler replies asking for ServerAuthEncrypted (the realm server's wrapper).
  # A world connection still only ever uses its own wrapper.
  defp deliver_auth_encrypted(%{connection_type: :world} = state, opcode, payload),
    do: do_send_encrypted_world_packet(state, opcode, payload)

  defp deliver_auth_encrypted(state, opcode, payload),
    do: do_send_encrypted_packet(state, opcode, payload)

  defp do_send_packet(state, opcode, payload) when is_atom(opcode) do
    case resolve_opcode(state, opcode) do
      {:ok, opcode_int} -> do_send_packet(state, opcode_int, payload)
      :error -> state
    end
  end

  defp do_send_packet(
         %{socket: socket, transport: transport, connection_type: conn_type} = state,
         opcode,
         payload
       ) do
    opcode_int = opcode
    packet = Framing.frame_packet(opcode_int, payload)

    case transport.send(socket, packet) do
      :ok ->
        Logger.debug(
          "[#{server_name(conn_type)}] Sent: #{Opcode.name(opcode)} (#{byte_size(payload)} bytes)"
        )

        state

      {:error, reason} ->
        Logger.warning("[#{server_name(conn_type)}] Failed to send packet: #{inspect(reason)}")
        state
    end
  end

  # A teleport the zone asked for: Teleport.teleport_to/2 and its packets.
  defp teleport(location, state) do
    {_result, packets, state} =
      case travel(location, state) do
        {:ok, packets, state} -> {:ok, packets, state}
        {:error, reason, packets, state} ->
          Logger.info("Teleport refused: #{inspect(reason)}")
          {:error, packets, state}
      end

    state =
      Enum.reduce(packets, state, fn {opcode, payload}, acc ->
        do_send_encrypted_world_packet(acc, opcode, payload)
      end)

    {:noreply, state}
  end

  # A Rapid Transport carries its fare, taken as the trip is made.
  defp travel(%{fare: _} = location, state), do: BezgelorWorld.RapidTransport.ride(state, location)
  defp travel(location, state), do: BezgelorProtocol.Teleport.teleport_to(state, location)

  # Send an encrypted packet wrapped in ServerRealmEncrypted (world server).
  # Uses opcode 0x03DC instead of 0x0076.
  defp do_send_encrypted_world_packet(%{state: :disconnected} = state, _opcode, _payload),
    do: state

  defp do_send_encrypted_world_packet(state, opcode, payload) when is_atom(opcode) do
    case resolve_opcode(state, opcode) do
      {:ok, opcode_int} -> do_send_encrypted_world_packet(state, opcode_int, payload)
      :error -> state
    end
  end

  defp do_send_encrypted_world_packet(
         %{
           socket: socket,
           transport: transport,
           connection_type: conn_type,
           encryption: encryption
         } = state,
         opcode,
         payload
       ) do
    opcode_int = opcode
    stats_started = PacketStats.sent_start()

    # The client skips a message over its size limit and says nothing to the player (the
    # store showed no offers for this). Most messages have the default, 0x1FFFE bytes, and
    # the envelope this goes out in is one of them (client 0x140335ec0, 0x140331990).
    if byte_size(payload) > @client_default_message_limit * 0.75 do
      Logger.warning(
        "[#{server_name(conn_type)}] #{Opcode.name(opcode_int)} is #{byte_size(payload)} bytes; " <>
          "the client drops a message over #{@client_default_message_limit} bytes: split it"
      )
    end

    # Build inner packet: opcode (16 bits) + payload
    inner =
      PacketWriter.new()
      |> PacketWriter.write_bits(opcode_int, 16)
      |> PacketWriter.write_bytes(payload)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    # Encrypt the inner packet
    case PacketCrypt.encrypt(encryption, inner) do
      {:ok, encrypted} ->
        # Build ServerRealmEncrypted payload: size (data length + 4) + encrypted data
        encrypted_payload =
          PacketWriter.new()
          |> PacketWriter.write_bits(byte_size(encrypted) + 4, 32)
          |> PacketWriter.write_bytes(encrypted)
          |> PacketWriter.flush_bits()
          |> PacketWriter.to_binary()

        # Frame with ServerRealmEncrypted opcode (0x03DC) for world server
        packet =
          Framing.frame_packet(Opcode.to_integer(:server_realm_encrypted), encrypted_payload)

        PacketStats.sent_stop(stats_started, opcode_int, byte_size(packet))

        case transport.send(socket, packet) do
          :ok ->
            Logger.debug(
              "[#{server_name(conn_type)}] Sent encrypted (world): #{Opcode.name(opcode)} (#{byte_size(payload)} bytes)"
            )

            state

          {:error, reason} ->
            handle_send_error(state, reason)
        end

      {:error, reason} ->
        Logger.error(
          "[#{server_name(conn_type)}] Encryption failed for #{Opcode.name(opcode)}: #{inspect(reason)}"
        )

        state
    end
  end

  # Send an encrypted packet wrapped in ServerAuthEncrypted (realm server).
  # This is used for realm server packets that need encryption.
  # The inner packet (opcode + payload) is encrypted with PacketCrypt,
  # then wrapped in a ServerAuthEncrypted container.
  defp do_send_encrypted_packet(%{state: :disconnected} = state, _opcode, _payload), do: state

  defp do_send_encrypted_packet(state, opcode, payload) when is_atom(opcode) do
    case resolve_opcode(state, opcode) do
      {:ok, opcode_int} -> do_send_encrypted_packet(state, opcode_int, payload)
      :error -> state
    end
  end

  defp do_send_encrypted_packet(
         %{
           socket: socket,
           transport: transport,
           connection_type: conn_type,
           encryption: encryption
         } = state,
         opcode,
         payload
       ) do
    opcode_int = opcode

    # Build inner packet: opcode (16 bits) + payload
    inner =
      PacketWriter.new()
      |> PacketWriter.write_bits(opcode_int, 16)
      |> PacketWriter.write_bytes(payload)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    # Encrypt the inner packet
    case PacketCrypt.encrypt(encryption, inner) do
      {:ok, encrypted} ->
        # Build ServerAuthEncrypted payload: size (data length + 4) + encrypted data
        # The +4 accounts for the size field itself
        encrypted_payload =
          PacketWriter.new()
          |> PacketWriter.write_bits(byte_size(encrypted) + 4, 32)
          |> PacketWriter.write_bytes(encrypted)
          |> PacketWriter.flush_bits()
          |> PacketWriter.to_binary()

        # Frame with ServerAuthEncrypted opcode (0x0076)
        packet =
          Framing.frame_packet(Opcode.to_integer(:server_auth_encrypted), encrypted_payload)

        case transport.send(socket, packet) do
          :ok ->
            Logger.debug(
              "[#{server_name(conn_type)}] Sent encrypted: #{Opcode.name(opcode)} (#{byte_size(payload)} bytes)"
            )

            state

          {:error, reason} ->
            handle_send_error(state, reason)
        end

      {:error, reason} ->
        Logger.error(
          "[#{server_name(conn_type)}] Encryption failed for #{Opcode.name(opcode)}: #{inspect(reason)}"
        )

        state
    end
  end

  # Unknown opcode atoms (invented names not in the NexusForever table) are dropped
  # with an error rather than crashing the connection.
  defp resolve_opcode(state, opcode) do
    case Opcode.fetch(opcode) do
      {:ok, value} ->
        {:ok, value}

      :error ->
        Logger.error(
          "[#{server_name(state.connection_type)}] Dropping packet with unknown opcode #{inspect(opcode)}"
        )

        :error
    end
  end

  # Handle send errors - mark connection as dead for fatal errors to prevent log floods
  defp handle_send_error(%{connection_type: conn_type} = state, reason) do
    case reason do
      fatal when fatal in [:enotconn, :closed, :econnreset, :epipe, :etimedout] ->
        # Only log once for fatal errors, mark as disconnected
        if state.state != :disconnected do
          Logger.warning("[#{server_name(conn_type)}] Connection lost: #{inspect(reason)}")
        end

        %{state | state: :disconnected}

      _ ->
        Logger.warning("[#{server_name(conn_type)}] Failed to send packet: #{inspect(reason)}")
        state
    end
  end

  # Data held for frames beyond the buffer limit ends the connection, whatever the frames say.
  defp check_buffer_size(%{buffer: buffer} = state) do
    max = ConnectionLimits.get(:game, :max_buffer_bytes)
    if byte_size(buffer) > max, do: {:error, {:buffer_over_limit, byte_size(buffer)}}, else: state
  end

  # A frame size that describes no frame, or a frame over the limit, leaves nothing that can
  # be framed after it: the error ends the connection (handle_info/2 for :tcp).
  defp process_buffer({:error, reason}), do: {:error, reason}

  defp process_buffer(%{buffer: buffer} = state) do
    max = ConnectionLimits.get(:game, :max_frame_bytes)

    case Framing.parse_packets(buffer, max_frame_bytes: max) do
      {:ok, packets, remaining} ->
        state = %{state | buffer: remaining}
        process_packets(packets, state)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp process_packets([], state), do: {:ok, state}

  defp process_packets([{opcode, payload} | rest], state) do
    case handle_packet(opcode, payload, state) do
      {:ok, state} ->
        process_packets(rest, state)

      {:error, reason} ->
        {:error, reason}
    end
  end

  # The network layer's ping (0x0000) travels bare, never inside a wrapper, on the realm and
  # the world connection alike. The client's frame reader takes a bare 0x0000 or 0x0001 before
  # any game message, so neither meets the world connection's wrapper check (ReadMessageFrame
  # 0x140331990). Its ping is a one-byte number below 20 (codec 0x14007b1d0, shared with the
  # pong); the next ping goes out at most every 500 ms and only once the last one has been
  # answered (0x140332dd0). The pong that answers it, also bare, carries the same byte; the
  # client times the round trip from it for GameLib.GetLatency (0x140333790).
  @ping 0x0000
  @pong 0x0001

  defp handle_packet(@ping, payload, state) do
    BezgelorProtocol.RateLimit.guard(state, :state, fn state ->
      {:ok, answer_ping(state, payload)}
    end)
  end

  defp handle_packet(opcode, payload, state) do
    start_time = System.monotonic_time(:microsecond)

    case Opcode.from_integer(opcode) do
      {:ok, opcode_atom} ->
        # Skip logging outer encrypted packet wrapper - inner handler logs the actual opcode
        unless opcode_atom in [:client_encrypted, :client_packed_world] do
          Logger.debug(
            "[#{server_name(state.connection_type)}] Recv: #{Opcode.name(opcode_atom)} (#{byte_size(payload)} bytes)"
          )
        end

        result = dispatch_to_handler(opcode_atom, payload, state, start_time)
        result

      {:error, :unknown_opcode} ->
        Logger.warning(
          "[#{server_name(state.connection_type)}] Unknown opcode: 0x#{Integer.to_string(opcode, 16)}"
        )

        {:ok, state}
    end
  end

  defp answer_ping(state, <<sequence>>), do: do_send_packet(state, @pong, <<sequence>>)

  defp answer_ping(state, payload) do
    Logger.debug(
      "[#{server_name(state.connection_type)}] Ping with a #{byte_size(payload)}-byte body, not answered"
    )

    state
  end

  # Wrapper opcodes that log inner content - suppress outer logging
  @wrapper_opcodes [:client_encrypted, :client_packed_world]

  defp dispatch_to_handler(opcode_atom, payload, state, start_time) do
    alias BezgelorProtocol.PacketRegistry

    case PacketRegistry.lookup(opcode_atom) do
      nil ->
        Logger.debug(
          "[#{server_name(state.connection_type)}] No handler for #{Opcode.name(opcode_atom)}"
        )

        BezgelorProtocol.PacketEvents.unhandled(state, opcode_atom)
        {:ok, state}

      handler ->
        # Per-family rate limits (BezgelorProtocol.RateLimit); the wrappers pass and
        # their handlers count the message inside.
        result = BezgelorProtocol.RateLimit.dispatch(state, opcode_atom, payload, handler)
        elapsed_us = System.monotonic_time(:microsecond) - start_time
        elapsed_ms = elapsed_us / 1000

        # Skip logging for wrapper packets (inner handler logs the actual opcode)
        log_handler_result? = opcode_atom not in @wrapper_opcodes

        case result do
          {:ok, new_state} ->
            if log_handler_result? do
              Logger.debug(
                "[#{server_name(state.connection_type)}] Handled #{Opcode.name(opcode_atom)} in #{Float.round(elapsed_ms, 2)}ms"
              )
            end

            {:ok, new_state}

          {:reply, reply_opcode, reply_payload, new_state} ->
            deliver(
              %{state | session_data: new_state.session_data},
              reply_opcode,
              reply_payload
            )

            Logger.debug(
              "[#{server_name(state.connection_type)}] #{Opcode.name(opcode_atom)} -> #{Opcode.name(reply_opcode)} in #{Float.round(elapsed_ms, 2)}ms"
            )

            {:ok, new_state}

          {:reply_encrypted, reply_opcode, reply_payload, new_state} ->
            # Send encrypted packet (for realm server)
            deliver_auth_encrypted(
              %{state | session_data: new_state.session_data},
              reply_opcode,
              reply_payload
            )

            Logger.debug(
              "[#{server_name(state.connection_type)}] #{Opcode.name(opcode_atom)} -> #{Opcode.name(reply_opcode)} (encrypted) in #{Float.round(elapsed_ms, 2)}ms"
            )

            {:ok, new_state}

          {:reply_multi, responses, new_state} ->
            # Send multiple packets in sequence
            updated_state = %{state | session_data: new_state.session_data}

            Enum.each(responses, fn {op, pl} ->
              deliver(updated_state, op, pl)
            end)

            Logger.debug(
              "[#{server_name(state.connection_type)}] #{Opcode.name(opcode_atom)} -> #{length(responses)} packets in #{Float.round(elapsed_ms, 2)}ms"
            )

            {:ok, new_state}

          {:reply_multi_encrypted, responses, new_state} ->
            # Send multiple encrypted packets in sequence (for realm server)
            updated_state = %{state | session_data: new_state.session_data}

            Enum.each(responses, fn {op, pl} ->
              deliver_auth_encrypted(updated_state, op, pl)
            end)

            Logger.debug(
              "[#{server_name(state.connection_type)}] #{Opcode.name(opcode_atom)} -> #{length(responses)} encrypted packets in #{Float.round(elapsed_ms, 2)}ms"
            )

            {:ok, new_state}

          {:reply_world_encrypted, reply_opcode, reply_payload, new_state} ->
            # Send encrypted packet using ServerRealmEncrypted (for world server)
            do_send_encrypted_world_packet(
              %{state | session_data: new_state.session_data},
              reply_opcode,
              reply_payload
            )

            Logger.debug(
              "[#{server_name(state.connection_type)}] #{Opcode.name(opcode_atom)} -> #{Opcode.name(reply_opcode)} (world encrypted) in #{Float.round(elapsed_ms, 2)}ms"
            )

            {:ok, new_state}

          {:reply_multi_world_encrypted, responses, new_state} ->
            # Send multiple encrypted packets using ServerRealmEncrypted (for world server)
            updated_state = %{state | session_data: new_state.session_data}

            Enum.each(responses, fn {op, pl} ->
              do_send_encrypted_world_packet(updated_state, op, pl)
            end)

            Logger.debug(
              "[#{server_name(state.connection_type)}] #{Opcode.name(opcode_atom)} -> #{length(responses)} world encrypted packets in #{Float.round(elapsed_ms, 2)}ms"
            )

            {:ok, new_state}

          {:error, reason} ->
            Logger.warning(
              "[#{server_name(state.connection_type)}] Handler error for #{Opcode.name(opcode_atom)}: #{inspect(reason)} (#{Float.round(elapsed_ms, 2)}ms)"
            )

            {:error, reason}

          # A handler returning an unknown shape (e.g. an unwired handler's
          # {:reply, op, payload, state, opts}) must not crash the connection.
          other ->
            Logger.error(
              "[#{server_name(state.connection_type)}] Unexpected result from #{inspect(handler)} for #{Opcode.name(opcode_atom)}: #{inspect(other, limit: 5)}"
            )

            {:ok, state}
        end
    end
  end

  # Terminate callback - persist quests and position on disconnect, clean up handlers
  @impl GenServer
  def terminate(_reason, state) do
    # Cancel the persistence timer if running
    if state.quest_persist_timer do
      Process.cancel_timer(state.quest_persist_timer)
    end

    reason = get_in(state.session_data, [:disconnect_reason]) || :disconnect
    # Time played is saved here too: a disconnect on a loading screen leaves no unit to leave with.
    state = save_played(state)
    _state = leave_world(state, reason)

    if state.connection_type == :world do
      Bezgelor.Events.emit(:session_disconnected, %{
        account_id: get_in(state.session_data, [:account_id]),
        reason: reason
      })
    end

    # Unregister session from WorldManager. Only world connections register one; the
    # realm connection also knows the account id, and must not reach for the world app
    # (which is not running in every deployment or test).
    account_id = get_in(state.session_data, [:account_id])

    if state.connection_type == :world and account_id do
      BezgelorWorld.WorldManager.unregister_session(account_id, self())
    end

    :ok
  end

  @doc "Reserve a character's build until the connection admits it or the loading timer expires."
  @spec start_ability_entry(map(), non_neg_integer()) ::
          {:ok, map()} | {:error, :busy | :ability_entry_expired}
  def start_ability_entry(state, character_id) do
    cond do
      ability_entry_expired?(state) ->
        {:error, :ability_entry_expired}

      match?(%{character_id: ^character_id}, state.session_data[:ability_entry]) ->
        # A repeated selection must not extend the original deadline.
        {:ok, state}

      true ->
        with :ok <- BezgelorProtocol.AbilityEntryGuard.claim(character_id) do
          state = abandon_ability_entry(state)
          timer = :erlang.start_timer(@ability_entry_timeout_ms, self(), :ability_entry)
          {:ok, put_in(state.session_data[:ability_entry], %{character_id: character_id, timer: timer})}
        end
    end
  end

  @doc "A pending initial entry has run out of loading time, even if its timer message is still queued."
  @spec ability_entry_expired?(map()) :: boolean()
  def ability_entry_expired?(%{session_data: %{ability_entry: %{timer: timer}}}),
    do: Process.read_timer(timer) in [false, 0]

  def ability_entry_expired?(_state), do: false

  @doc "Cancel the pending timer and release the claim after admitting the character to its zone."
  @spec finish_ability_entry(map()) :: map()
  def finish_ability_entry(%{session_data: %{ability_entry: entry} = session} = state) do
    state = %{state | session_data: Map.delete(session, :ability_entry)}
    Process.cancel_timer(entry.timer)
    BezgelorProtocol.AbilityEntryGuard.release(entry.character_id)
    state
  end

  def finish_ability_entry(state), do: state

  @doc """
  Take the connection's player out of the world: on logout back to character
  select (the connection stays open) and on disconnect.

  The zone instance drops the player (other players get ServerEntityDestroy),
  quests and position are persisted, the WorldManager session is unregistered,
  and the connection stops being a viewer of any creature. The client has unloaded the world by then, so a creature
  ServerEntityCommand reaching it is an "Unhandled network message" error.

  The world keys are removed from session_data so a late movement packet can't
  re-register creature views. Calling it when not in the world does nothing.
  Must run in the connection process.
  """
  @spec leave_world(map(), atom()) :: map()
  def leave_world(state, reason \\ :logout)

  def leave_world(%{connection_type: :world} = state, reason) do
    if get_in(state.session_data, [:entity_guid]) != nil do
      session_logout(state.session_data, reason)
      BezgelorProtocol.MovementCheck.log_totals(state.session_data)

      state = save_played(state)

      # Leave the zone first: the zone instance owns the player's world state, so
      # its final entity is what gets persisted.
      # Mid-flight on a taxi: land at the destination first, so that's saved.
      state = state |> BezgelorProtocol.TaxiFlight.land() |> leave_zone()
      character = get_in(state.session_data, [:character])

      # The player's progression tracker (achievements, titles, reputation) ends
      # with the session; its changes were written as they happened.
      if character && character.id, do: BezgelorWorld.Progress.stop(character.id)

      if character && character.id do
        # What the zone queued for the character (loot, experience, quest
        # progress, BezgelorDb.WriteBehind) is written before it is released.
        BezgelorDb.WriteBehind.flush(character.id)
        # The character's session cache goes with the session (BezgelorDb.WriteBehind).
        BezgelorDb.WriteBehind.close_session(character.id)
        persist_position_on_logout(character, state.session_data)
        # Inside an instance: its place is kept for a relog (BezgelorWorld.Instances).
        BezgelorWorld.Instances.logged_out(state.session_data)
        # Friends are told, channels forgotten (BezgelorWorld.Social.Presence).
        BezgelorWorld.Social.Presence.offline(character.id, self())
        BezgelorWorld.Guild.Manager.logout(character.id, self())
      end

      # The in-world session (chat, whispers); world entry registers it again.
      if account_id = get_in(state.session_data, [:account_id]),
        do: BezgelorWorld.WorldManager.unregister_session(account_id, self())
    end

    BezgelorProtocol.CreatureView.clear(state.session_data)

    state = abandon_ability_entry(state)

    update_in(
      state.session_data,
      &Map.drop(&1, [
        :entity_guid,
        :entity,
        :world_id,
        :instance_id,
        :zone_key,
        :map_entry_ref,
        :entered_map_entry_ref,
        :visible_creatures,
        :hidden_creatures,
        :last_view_sync,
        :taxi_flight,
        :taxi_vendor,
        :airborne_on_leave,
        :logout
      ])
    )
  end

  def leave_world(state, _reason), do: state

  defp abandon_ability_entry(%{session_data: %{ability_entry: _} = session} = state) do
    # A queued ClientEnteredWorld must not be able to join the old map after another owner edits it.
    session =
      Map.drop(session, [:character, :character_id, :character_name, :spawn_location, :map_entry_ref])

    finish_ability_entry(%{state | session_data: session})
  end

  defp abandon_ability_entry(state), do: state

  # Why the connection ends, for the event stream's session.logout / session.disconnected.
  defp disconnect_reason(state, reason) do
    if is_map(state.session_data),
      do: %{state | session_data: Map.put_new(state.session_data, :disconnect_reason, reason)},
      else: state
  end

  defp save_played(%{connection_type: :world} = state),
    do: %{state | session_data: BezgelorProtocol.PlayedTime.stop(state.session_data)}

  defp save_played(state), do: state

  # session.logout on the event stream: the character left the world.
  defp session_logout(session, reason) do
    character = session[:character]

    played_s =
      case session[:world_entered_at] do
        t when is_integer(t) -> System.monotonic_time(:second) - t
        _ -> nil
      end

    Bezgelor.Events.emit(:session_logout, %{
      account_id: session[:account_id],
      character_id: character && character.id,
      world_id: session[:world_id],
      world_zone_id: session[:zone_id],
      instance_id: session[:instance_id],
      reason: reason,
      played_s: played_s
    })
  end

  # Remove the player from its zone instance and adopt the zone's final entity
  # (authoritative position/rotation) for logout persistence.
  defp leave_zone(state) do
    entity_guid = get_in(state.session_data, [:entity_guid])
    # Zone.Instance is keyed by world id; session_data[:zone_id] is the WorldZone.
    world_id = get_in(state.session_data, [:world_id])
    instance_id = get_in(state.session_data, [:instance_id]) || 1

    with true <- state.connection_type == :world and entity_guid != nil and world_id != nil,
         # The zone says, in the call that drops the player, whether a fall was still under way
         # (the window was closed before landing): then the place is mid-air, and the logout write
         # must not store it. One call, so a busy zone cannot turn an answer into "mid-air".
         {:ok, entity, airborne} <-
           BezgelorWorld.Zone.Instance.leave_status({world_id, instance_id}, entity_guid) do
      state = put_in(state.session_data[:airborne_on_leave], airborne)
      put_in(state.session_data[:entity], entity)
    else
      _ -> state
    end
  catch
    # Zone instance gone or busy: fall back to the connection's own copy.
    :exit, _ -> state
  end

  # Persist character position on logout. Mid-air at the leave (see leave_zone/1): nothing is
  # written, so the last grounded place (the periodic save's, or the logout before it) stands.
  defp persist_position_on_logout(character, %{airborne_on_leave: true}) do
    Logger.info("Character #{character.id} left mid-air: its last grounded place is kept")
    :ok
  end

  defp persist_position_on_logout(character, session_data) do
    entity = session_data[:entity]
    zone_id = session_data[:zone_id]
    world_id = session_data[:world_id]

    # Only persist if we have valid entity position data
    if entity && entity.position do
      {x, y, z} = entity.position

      {rot_x, rot_y, rot_z} =
        case entity.rotation do
          {rx, ry, rz} -> {rx, ry, rz}
          _ -> {0.0, 0.0, 0.0}
        end

      position_attrs = %{
        location_x: x,
        location_y: y,
        location_z: z,
        rotation_x: rot_x,
        rotation_y: rot_y,
        rotation_z: rot_z,
        world_zone_id: zone_id,
        world_id: world_id
      }

      # Every field is written: `character` is the one held since login, and an in-world
      # teleport has saved places it does not have.
      case Characters.save_position(character.id, position_attrs) do
        :ok ->
          Logger.debug(
            "Saved position for character #{character.id} at logout: #{inspect({x, y, z})}"
          )

          :ok

        {:error, reason} ->
          Logger.error(
            "Failed to save position for character #{character.id}: #{inspect(reason)}"
          )

          :ok
      end
    else
      :ok
    end
  end

  # Helper to get human-readable server name for logging
  defp server_name(:auth), do: "Auth"
  defp server_name(:realm), do: "Realm"
  defp server_name(:world), do: "World"
  defp server_name(other), do: "#{other}"

  # Generate a short connection ID for log tracing
  # Format: port + 3-char random suffix (e.g., "52341abc")
  defp generate_conn_id(port) do
    suffix = :crypto.strong_rand_bytes(2) |> Base.encode16(case: :lower) |> binary_part(0, 3)
    "#{port}#{suffix}"
  end
end
