defmodule BezgelorProtocol.CreatureView do
  @moduledoc """
  Keeps a player connection's view of nearby creatures in sync.

  The client only knows units it was sent a ServerEntityCreate for. As the player
  moves, creatures that come within #{200} units are created and those beyond
  #{220} (hysteresis avoids flicker at the edge) are destroyed. Each connection
  records its creatures in `session_data[:visible_creatures]` and in
  `BezgelorWorld.CreatureViewers`, which is how creature movement reaches exactly
  the players who can see that creature.

  Runs inside the connection process.
  """

  @compile {:no_warn_undefined, [BezgelorWorld.CreatureManager, BezgelorWorld.CreatureViewers]}

  alias BezgelorProtocol.{Connection, CreatureMovement}
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityDestroy}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.{CreatureManager, CreatureViewers}

  require Logger

  @view_range 200.0
  @forget_range 220.0
  # Re-check visibility after moving this far or this long, whichever comes first.
  @sync_distance 8.0
  @sync_interval_ms 1_000

  @doc "A unit within this distance of a player is created for it."
  @spec view_range() :: float()
  def view_range, do: @view_range

  @doc "A unit the player knows is destroyed for it beyond this distance."
  @spec forget_range() :: float()
  def forget_range, do: @forget_range

  @doc """
  Initial view on world entry: returns the packets to send and the updated
  session_data (visible set registered).
  """
  @spec enter_world(map(), non_neg_integer(), {float(), float(), float()}) :: {list(), map()}
  def enter_world(session_data, world_id, position) do
    clear(session_data)

    # (The units the zone keeps from this player: their quest state does not show them.)
    hidden = hidden_units(zone(session_data, world_id), session_data[:entity_guid])

    creatures =
      zone(session_data, world_id)
      |> creatures_in_range(position, @view_range)
      |> Enum.reject(&MapSet.member?(hidden, &1.entity.guid))
      |> Enum.filter(&shown_to?(&1, session_data[:entity_guid]))

    packets = Enum.flat_map(creatures, &packets_for/1)
    guids = MapSet.new(creatures, & &1.entity.guid)
    Enum.each(guids, &CreatureViewers.add(&1, self()))

    Logger.info("Zone entry: #{MapSet.size(guids)} creatures in view")

    session_data =
      session_data
      |> Map.put(:visible_creatures, guids)
      |> Map.put(:hidden_creatures, hidden)
      |> Map.put(:last_view_sync, {position, now()})

    {packets, session_data}
  end

  @doc """
  Re-check visibility after the player moved (throttled). Sends creates/destroys
  to this connection and returns the updated state.
  """
  @spec maybe_sync(map()) :: map()
  def maybe_sync(%{session_data: session_data} = state) do
    with world_id when not is_nil(world_id) <- session_data[:world_id],
         %{position: position} when not is_nil(position) <- session_data[:entity],
         true <- due?(session_data[:last_view_sync], position) do
      %{state | session_data: sync(session_data, world_id, position)}
    else
      _ -> state
    end
  end

  @doc "Drop this connection's view (disconnect, zone change)."
  @spec clear(map()) :: :ok
  def clear(_session_data) do
    CreatureViewers.remove_all(self())
  end

  @doc """
  Is the creature shown to the player `player_guid`? A unit spawned for one player alone (its
  spawn definition's `only_for`, such as their Discovery Stash) is shown to them and to no one
  else; every other creature is shown to all.
  """
  @spec shown_to?(map(), non_neg_integer() | nil) :: boolean()
  def shown_to?(%{spawn_def: %{only_for: owner}}, player_guid) when not is_nil(owner),
    do: owner == player_guid

  def shown_to?(_creature_state, _player_guid), do: true

  @doc "ServerEntityCreate, plus the current movement if the creature is mid-path."
  @spec packets_for(map()) :: [{atom(), binary()}]
  def packets_for(creature_state) do
    create = ServerEntityCreate.from_creature(creature_state)

    # Tagged by a player (BezgelorWorld.Zone.Loot): late viewers see the tag too.
    create =
      case Map.get(creature_state, :tag) do
        {unit, group} -> %{create | unit_tag_owner: unit, group_tag_owner: group}
        _ -> create
      end

    {:ok, writer} = ServerEntityCreate.write(create, PacketWriter.new())
    create_packet = {:server_entity_create, PacketWriter.to_binary(writer)}
    ai = creature_state.ai

    # Not for a corpse: bit 0x100 of the second word is the client's corpse state.
    flags =
      if ai.state == :dead,
        do: [],
        else: unit_flags_packet(create.guid, Map.get(creature_state.entity, :creature_id))

    movement =
      cond do
        platform = platform_movement(creature_state) -> [platform]
        spline = spline_movement(creature_state) -> [spline]
        ai.state in [:patrol, :wandering] and length(ai.movement_path || []) > 1 ->
          build_movement_packet(creature_state)
        # (a unit a script holds where it put it, `:still`: a viewer who comes later is told so too, or the client
        # would stand the unit on the ground under it)
        Map.get(creature_state, :still) == true -> [held(creature_state.entity)]
        true -> []
      end

    # Not for a corpse: death clears a unit's effects for those who watched.
    effects =
      if ai.state == :dead,
        do: [],
        else: visual_effects_packet(create.guid, Map.get(creature_state.entity, :creature_id))

    [create_packet | flags ++ effects ++ movement]
  end

  # The creature's unit flags, when it has them (BezgelorData.UnitFlags).
  defp unit_flags_packet(guid, creature_id) do
    case BezgelorData.UnitFlags.get(creature_id) do
      {flags, ui_flags} ->
        packet = %BezgelorProtocol.Packets.World.ServerUnitFlags{unit_id: guid, flags: flags, ui_flags: ui_flags}
        {:ok, writer} = BezgelorProtocol.Packets.World.ServerUnitFlags.write(packet, PacketWriter.new())
        [{:server_unit_flags, PacketWriter.to_binary(writer)}]

      nil ->
        []
    end
  end

  # A moving platform (BezgelorWorld.Zone.Platforms): its path from where it is now.
  defp platform_movement(%{platform: %{spline: spline, started: started}, entity: entity}) do
    commands = CreatureMovement.platform_commands(spline, now() - started)
    {:server_entity_command, CreatureMovement.encode(entity.guid, commands)}
  end

  defp platform_movement(_creature_state), do: nil

  defp held(entity) do
    {:server_entity_command,
     CreatureMovement.encode(entity.guid, [
       %{type: :set_state, state: 0},
       %{type: :set_move_defaults, blend: false},
       %{type: :set_position, position: entity.position, blend: false},
       %{type: :set_rotation, rotation: entity.rotation || {0.0, 0.0, 0.0}, blend: false}
     ])}
  end

  # A creature following a client table spline: send the spline from where it is
  # now; the client carries on from that time parameter.
  defp spline_movement(%{ai: ai, entity: entity}) do
    case BezgelorCore.AI.spline_progress(ai, now()) do
      {_elapsed, t} ->
        {:server_entity_command,
         CreatureMovement.encode(entity.guid, CreatureMovement.spline_commands(ai.patrol_spline, t))}

      nil ->
        nil
    end
  end

  defp sync(session_data, world_id, position) do
    known = session_data[:visible_creatures] || MapSet.new()
    # (A unit the zone hid from this player, a quest object they used up, stays out.)
    hidden = session_data[:hidden_creatures] || MapSet.new()

    # The zone works out the difference: only the newcomers' states come back.
    {entering, leaving} = view_diff(zone(session_data, world_id), position, known, hidden)

    # (A unit spawned for another player alone stays out too, `shown_to?/2`.)
    entering =
      Enum.filter(entering, fn {_guid, creature} ->
        shown_to?(creature, session_data[:entity_guid])
      end)

    Enum.each(entering, fn {guid, creature} ->
      CreatureViewers.add(guid, self())

      Enum.each(packets_for(creature), fn {opcode, data} ->
        Connection.send_packet(self(), opcode, data)
      end)
    end)

    Enum.each(leaving, fn guid ->
      CreatureViewers.remove(guid, self())

      {:ok, writer} =
        ServerEntityDestroy.write(%ServerEntityDestroy{guid: guid}, PacketWriter.new())

      Connection.send_packet(self(), :server_entity_destroy, PacketWriter.to_binary(writer))
    end)

    if entering != [] or leaving != [] do
      Logger.debug("View sync: +#{length(entering)} -#{length(leaving)} creatures")
    end

    visible =
      known
      |> MapSet.difference(MapSet.new(leaving))
      |> MapSet.union(MapSet.new(entering, fn {guid, _} -> guid end))

    session_data
    |> Map.put(:visible_creatures, visible)
    |> Map.put(:last_view_sync, {position, now()})
  end

  defp due?(nil, _position), do: true

  defp due?({last_position, last_time}, position) do
    distance(last_position, position) >= @sync_distance or now() - last_time >= @sync_interval_ms
  end

  # The zone instance the connection's player is in (instanced worlds have
  # several; BezgelorWorld.Instances).
  defp zone(session_data, world_id), do: {world_id, session_data[:instance_id] || 1}

  defp hidden_units(_zone, nil), do: MapSet.new()

  defp hidden_units(zone, guid) do
    CreatureManager.hidden_units(zone, guid)
  catch
    :exit, _ -> MapSet.new()
  end

  # With the zone gone there is nothing in view: every known creature leaves it.
  defp view_diff(zone, position, known, hidden) do
    CreatureManager.view_diff(zone, position, @view_range, @forget_range, known, hidden)
  catch
    :exit, reason ->
      Logger.warning("CreatureManager unavailable for view sync: #{inspect(reason)}")
      {[], Enum.to_list(known)}
  end

  defp creatures_in_range(zone, position, range) do
    # Corpses stay in view (their ServerEntityCreate carries 0 health) until
    # they respawn.
    CreatureManager.get_creatures_in_range(zone, position, range, include_dead: true)
  catch
    :exit, reason ->
      Logger.warning("CreatureManager unavailable for view sync: #{inspect(reason)}")
      []
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}) do
    :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
  end

  defp now, do: System.monotonic_time(:millisecond)

  # Build a movement packet for a creature that's already moving
  # Calculates remaining path based on elapsed time to avoid sending stale movement
  defp build_movement_packet(creature_state) do
    alias BezgelorCore.Movement

    ai = creature_state.ai
    guid = creature_state.entity.guid
    path = ai.movement_path
    speed = if ai.state == :patrol, do: ai.patrol_speed, else: ai.wander_speed

    # Calculate how much time has elapsed since movement started
    now = System.monotonic_time(:millisecond)
    elapsed = if ai.movement_start_time, do: now - ai.movement_start_time, else: 0
    duration = ai.movement_duration || 0

    # If more than 80% of movement time has elapsed, the AI tick will soon
    # determine movement is complete and start a new segment. Don't send stale movement.
    # Instead, let the creature appear at its last path point (destination).
    if duration > 0 and elapsed >= duration * 0.8 do
      []
    else
      # Calculate remaining path from estimated current position
      {adjusted_path, _remaining_duration} =
        if elapsed > 0 and duration > 0 and length(path) >= 2 do
          # Estimate current position along the path
          progress = min(1.0, elapsed / duration)
          current_pos = Movement.interpolate_path(path, progress)

          # Build remaining path from current position to destination
          destination = List.last(path)
          remaining_path = Movement.direct_path(current_pos, destination)
          # At least 100ms
          remaining_duration = max(100, duration - elapsed)

          {remaining_path, remaining_duration}
        else
          {path, duration}
        end

      # Only send if we have a valid path
      if length(adjusted_path) >= 2 do
        # Same commands as CreatureManager.broadcast_creature_movement
        data = CreatureMovement.encode(guid, CreatureMovement.path_commands(adjusted_path, speed))

        [{:server_entity_command, data}]
      else
        []
      end
    end
  end

  # A creature's lasting visual effects, right after it is created (BezgelorData.CreatureVisualEffects).
  defp visual_effects_packet(guid, creature_id) do
    case BezgelorData.CreatureVisualEffects.get(creature_id) do
      [] ->
        []

      ids ->
        # The handle is the same for the same unit and effect, so it can be named again later.
        effects =
          for id <- ids,
              do: %{effect_id: :erlang.phash2({guid, id}, 0x7FFFFFFF), unit_id: guid, visual_effect_id: id}

        packet = %BezgelorProtocol.Packets.World.ServerSpellVisualListAdd{effects: effects}
        {:ok, writer} = BezgelorProtocol.Packets.World.ServerSpellVisualListAdd.write(packet, PacketWriter.new())
        [{:server_spell_visual_list_add, PacketWriter.to_binary(writer)}]
    end
  end
end
