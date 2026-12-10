defmodule BezgelorProtocol.Handler.WorldEntryHandler do
  @moduledoc """
  ClientEnteredWorld: the client has loaded the world it was sent by
  ServerChangeWorld (`BezgelorProtocol.MapEntry`, at login and on every
  teleport) and the player joins it (NexusForever `Player.OnEnteredWorld`).

  This is the one world-entry path, and it is idempotent: it runs at login, after
  every teleport that rebuilds the map (within a world, across worlds, into and
  out of instances). A duplicate ClientEnteredWorld for a map already joined is
  ignored:

  1. Leave any zone instance this connection is still in (`:zone_key`), unless
     it is the one being entered (the zone then replaces the registration).
  2. Sessions, progression, presence: WorldManager's session (replaced), the
     progression tracker (one per character, kept), achievements re-sent (NF
     `AchievementManager.SendInitialPackets` on every map add), the inbox (all of
     it at login, again without the chime on re-entry: NF `MailManager`).
  3. Join the zone instance chosen at map entry (`session_data[:instance_id]`,
     picked by `BezgelorWorld.Instances` for instanced worlds); the zone
     introduces the players to each other and sends the player's stats, quests'
     path episodes, resources, auras and scripts' hooks.
  4. Tell `BezgelorWorld.Instances` the player is inside (occupancy, unload).
  5. Creatures around, the quest log and any transfer action set change, then
     ServerPlayerEnteredWorld (dismisses the loading screen). The player's own
     ServerEntityCreate went out with the map entry (NF `AddVisible(self)` in
     `OnAddToMap`) and is not repeated.
  """

  @behaviour BezgelorProtocol.Handler
  @compile {:no_warn_undefined,
            [
              BezgelorWorld.Zone.PlayerQuests,
              BezgelorWorld.Quest.QuestLog,
              BezgelorWorld.Quest.Abilities,
              BezgelorWorld.Mail.Service,
              BezgelorWorld.Guild.Manager,
              BezgelorWorld.Marketplace,
              BezgelorWorld.Marketplace.Notifier,
              BezgelorWorld.LiveEvents,
              BezgelorWorld.Notices,
              BezgelorWorld.Progress,
              BezgelorWorld.WorldManager,
              BezgelorWorld.Instances,
              BezgelorWorld.Zone.Instance,
              BezgelorWorld.Zone.InstanceSupervisor
            ]}

  alias BezgelorProtocol.Packets.World.{ServerPlayerEnteredWorld, ServerSpecChanged}

  alias BezgelorWorld.Zone.PlayerQuests

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorCore.Entity
  alias BezgelorWorld.Progress
  alias BezgelorWorld.WorldManager
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance
  alias BezgelorWorld.Zone.InstanceSupervisor

  require Logger

  @impl true
  def handle(_payload, state) do
    character = state.session_data[:character]
    map_entry_ref = state.session_data[:map_entry_ref]

    cond do
      is_nil(character) ->
        Logger.warning("ClientEnteredWorld received without character selected")
        {:error, :no_character_selected}

      Connection.ability_entry_expired?(state) ->
        {:error, :ability_entry_expired}

      is_reference(map_entry_ref) and map_entry_ref == state.session_data[:entered_map_entry_ref] ->
        {:reply_multi_world_encrypted, [], state}

      true ->
        spawn_player(character, state)
    end
  end

  defp spawn_player(character, state) do
    session = state.session_data
    # A login (not a teleport's re-entry): mail chime, zone scripts' on_login
    # (NF Player.OnLogin when PreviousMap is null).
    login? = is_nil(session[:pending_teleport])

    # Where the map entry put the player (MapEntry's spawn), or the stored location.
    spawn_location = session[:spawn_location]

    spawn =
      if spawn_location do
        %{position: spawn_location.position, rotation: spawn_location.rotation}
      else
        %{
          position:
            {character.location_x || 0.0, character.location_y || 0.0,
             character.location_z || 0.0},
          rotation:
            {character.rotation_x || 0.0, character.rotation_y || 0.0,
             character.rotation_z || 0.0}
        }
      end

    guid = BezgelorCore.EntityId.player(character.id)

    entity =
      character
      |> Entity.from_character(guid)
      |> Map.merge(%{position: spawn.position, rotation: spawn.rotation})

    zone_id = if spawn_location, do: spawn_location.zone_id, else: character.world_zone_id
    world_id = if spawn_location, do: spawn_location.world_id, else: character.world_id
    instance_id = session[:instance_id] || 1
    zone_key = {world_id, instance_id}

    # 1. Still registered in another zone instance (ClientEnteredWorld without a
    # teleport having left it): leave it first.
    leave_other_zone(session[:zone_key], zone_key, guid)

    # The quest log (NexusForever QuestManager.SendInitialPackets). The zone
    # instance loads the same log from the quest store when the player enters.
    # The communicator actions the client sent while loading (before this packet)
    # are applied to it: BezgelorWorld.Quest.EarlyCalls.
    {quest_log, early_quest_changes} = PlayerQuests.load(character, session[:pending_communicator] || [])
    # The Accepted quests' SpellSuccess objectives put their spells on the tracker.
    quest_ability_packets = BezgelorWorld.Quest.Abilities.entry_packets(quest_log)

    account_id = session[:account_id]

    # 2. The progression tracker (achievements, titles, reputation): one per
    # character, kept across teleports and stopped when the player leaves the
    # world. Handlers run in the Connection process, so the client is `self()`.
    Progress.start_tracker(self(), character)
    Progress.send_initial(character.id)

    state = %{
      state
      | session_data:
          Map.merge(session, %{
            entity_guid: guid,
            entity: entity,
            in_world: true,
            zone_id: zone_id,
            # The zone is the spawn's, not a client report (BezgelorProtocol.WorldZone).
            zone_reported: false,
            world_id: world_id,
            instance_id: instance_id,
            zone_key: zone_key,
            # The movement check starts afresh; the new zone reports the speed properties.
            move_check: nil,
            zone_probe: nil,
            move_speed_multiplier: nil,
            mount_speed_multiplier: nil,
            world_entered_at: if(login?, do: System.monotonic_time(:second), else: session[:world_entered_at])
          })
    }

    # Its time played is counted from here (/played).
    state = %{state | session_data: BezgelorProtocol.PlayedTime.start(Map.put(state.session_data, :character, character))}

    Logger.info(
      "Player '#{character.name}' (GUID: #{guid}, Level: #{character.level}) entered world " <>
        "zone_id=#{zone_id} world_id=#{world_id} instance=#{instance_id} at #{inspect(entity.position)} " <>
        "with #{map_size(quest_log.quests)} quests#{if login?, do: "", else: " (re-entry)"}"
    )

    if login?,
      do:
        Bezgelor.Events.emit(:session_world_entered, %{
          account_id: account_id,
          character_id: character.id,
          world_id: world_id,
          world_zone_id: zone_id,
          instance_id: instance_id,
          level: character.level
        })

    # WorldManager's session (replaced on re-entry) for chat, whispers and the portal.
    WorldManager.register_session(account_id, character.id, character.name, self())
    WorldManager.set_entity_guid(account_id, guid)
    WorldManager.update_session_zone(account_id, world_id, instance_id)
    Progress.attach_zone(character.id, zone_key, guid)

    # The inbox: all of it at login, again (no chime) on re-entry.
    BezgelorWorld.Mail.Service.login(character.id, self())
    # The player's guilds, circles and bank access (a re-entry on the same connection sends nothing).
    BezgelorWorld.Guild.Manager.login(character, self())
    # An exchange switched off by staff stays off for whoever logs in after it.
    for packet <- BezgelorWorld.Marketplace.login_packets(), do: BezgelorWorld.Marketplace.Notifier.transmit(self(), packet)
    # Login notices (chat lines, a window): a few seconds later, once the client's UI is up.
    if login?, do: BezgelorWorld.Notices.login(account_id, character.id, self())
    # The live events (holidays) that are on, for the client's event list.
    if login?, do: BezgelorWorld.LiveEvents.login(self())

    # 3. The zone instance owns the player's world state from here on. It needs
    # the WorldZone the player is in (path episodes): after a teleport to
    # coordinates it is 0 until the client reports it (ClientZoneChange).
    character =
      if is_integer(zone_id) and is_map_key(character, :world_zone_id),
        do: %{character | world_zone_id: zone_id},
        else: character

    # `:arriving`: the client has only just loaded (BezgelorWorld.Zone.Arrival).
    character = Map.merge(character, %{login: login?, arriving: true})
    map_entry_ref = session[:map_entry_ref]

    {state, spec_packets} =
      case enter_zone(zone_key, entity, character, carried_spell_state(session), map_entry_ref) do
        :ok ->
          {put_in(state.session_data[:entered_map_entry_ref], map_entry_ref),
           transfer_spec_packets(session[:pending_teleport], Map.get(character, :active_spec))}

        {:error, _} ->
          {state, []}
      end

    state = Connection.finish_ability_entry(state)

    # The movement mode the client reported (it does so once, with its combat
    # options): the new zone needs it for Sprint mode (Zone.Mobility).
    with mode when is_integer(mode) <- state.session_data[:move_speed_mode],
         do: ZoneInstance.mobility(zone_key, entity.guid, {:move_speed, mode})

    # 4. Occupancy of an instanced world (unload timer, group checks, resets).
    BezgelorWorld.Instances.entered(zone_key, character.id, self())

    # A vanity pet summoned before a teleport is summoned again here (NexusForever
    # Player.OnAddToMap with PendingTeleport.VanityPetId).
    with creature_id when is_integer(creature_id) <- session[:vanity_pet],
         false <- login? do
      ZoneInstance.summon_vanity_pet(zone_key, guid, creature_id)
    end

    # NexusForever Player.OnEnteredWorld: the teleport (if any) is complete.
    state =
      update_in(state.session_data, &Map.drop(&1, [:pending_teleport, :carried_cooldowns, :pending_communicator]))

    # The zone the map puts the player in (a teleport to coordinates knows none): it
    # enters it now that it is in the zone instance (BezgelorProtocol.WorldZone).
    # A world without a zone map (an instance): the zone it arrives in (BezgelorProtocol.WorldZone.arrived/2).
    # The zone rings its server-started calls on entry (`entry_complete/1`): like after an in-world
    # teleport they wait until the client reports its zone, or `HeldCalls.hold_ms/0` has passed. Sent
    # while the client was still settling in, a call ran the Datachron's handler past the client's limit
    # ("Lua event handler has exceeded 6090 ms", 1.2.1).
    state =
      state
      |> then(&update_in(&1.session_data, fn s -> hold_entry_calls(Map.put(s, :entered_at_entry, false)) end))
      |> BezgelorProtocol.WorldZone.moved(spawn.position)
      |> BezgelorProtocol.WorldZone.arrived(zone_id)
      |> BezgelorProtocol.WorldZone.entry_complete()

    # 5. Creatures near the player; registers this connection's visible set so
    # later movement updates and creature movement stay in sync (CreatureView).
    {creature_packets, session_data} =
      BezgelorProtocol.CreatureView.enter_world(state.session_data, world_id, spawn.position)

    state = %{state | session_data: session_data}

    Logger.debug(
      "Sending #{length(creature_packets)} creature entity packets to player at #{inspect(spawn.position)}"
    )

    # Dismiss loading after the creatures, quest and action set packets. The zone's
    # map scripts (BezgelorWorld.Scripts) send the entry cinematics right after.
    final_packets =
      creature_packets ++
        early_quest_changes ++
        quest_ability_packets ++
        spec_packets ++
        [{:server_player_entered_world, encode(%ServerPlayerEnteredWorld{})}]

    {:reply_multi_world_encrypted, final_packets, state}
  end

  # Switch: `config :bezgelor_world, hold_calls_at_entry: false` sends a world entry's calls at once,
  # as 1.2.1 did.
  defp hold_entry_calls(session) do
    if Application.get_env(:bezgelor_world, :hold_calls_at_entry, true) != false,
      do: BezgelorProtocol.HeldCalls.start(session),
      else: session
  end

  # The transfer's bars are already loaded, but it skips ServerPlayerCreate.
  # Tell the client if the destination restored a different effective set.
  defp transfer_spec_packets(%{previous_spec: previous}, active)
       when is_integer(active) and active != previous,
       do: [{:server_spec_changed, encode(%ServerSpecChanged{action_set_index: active})}]

  defp transfer_spec_packets(_pending, _active), do: []

  # The connection is still in another zone instance: leave it. Same instance:
  # the zone replaces the registration itself (Zone.Instance.enter/7).
  defp leave_other_zone(nil, _zone_key, _guid), do: :ok
  defp leave_other_zone(zone_key, zone_key, _guid), do: :ok

  defp leave_other_zone(previous_zone, _zone_key, guid) do
    ZoneInstance.leave(previous_zone, guid)
  catch
    :exit, _ -> :ok
  end

  # Keep deadlines through loading and the destination's zone-entry call.
  defp carried_spell_state(session) do
    pending = session[:pending_teleport] || %{}

    %{
      cooldowns: session[:carried_cooldowns] || %{},
      shared_cooldowns: Map.get(pending, :shared_cooldowns, %{}),
      shared_cooldown_resets: Map.get(pending, :shared_cooldown_resets, %{}),
      cooldown_auras: Map.get(pending, :cooldown_auras, %{}),
      charges: Map.get(pending, :charges, %{})
    }
  end

  defp enter_zone(
         {world_id, instance_id} = zone_key,
         entity,
         character,
         spell_state,
         map_entry_ref
       ) do
    # An instanced world's instance was started by BezgelorWorld.Instances (with
    # its spawns and owner); it starts it again if it stopped meanwhile.
    started =
      if instance_id == 1,
        do: InstanceSupervisor.get_or_start_instance(world_id, instance_id),
        else: BezgelorWorld.Instances.ensure_running(zone_key)

    case started do
      {:ok, _pid} ->
        ZoneInstance.enter(
          zone_key,
          entity,
          character,
          self(),
          %{},
          map_entry_ref,
          spell_state
        )

      {:error, reason} = error ->
        Logger.error(
          "Could not enter zone instance #{world_id}/#{instance_id}: #{inspect(reason)}"
        )

        error
    end
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
