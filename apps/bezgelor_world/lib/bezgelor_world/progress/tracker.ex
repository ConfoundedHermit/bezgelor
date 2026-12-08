defmodule BezgelorWorld.Progress.Tracker do
  @moduledoc """
  One online character's progression: its achievements, titles and reputation
  (`BezgelorWorld.Progress.Engine` holds the rules; this is the process around
  them).

  A tracker starts when the player enters the world, lives across zone changes
  and teleports, and stops with the connection (`Progress.stop/1` on logout, or
  its monitor on a drop). It is not linked to the connection or the zone, so a
  crash here loses only the event being handled and neither takes anything
  down; `restart: :temporary` and the next world entry starts a fresh one from
  the database, which has everything up to the previous event (every change is
  written as it happens).

  Events arrive as plain messages (`BezgelorWorld.Progress.publish/2`), so the
  zone never waits for achievements.
  """

  use GenServer, restart: :temporary

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerAchievementList
  alias BezgelorWorld.Progress.{Achievements, Effects, Engine, PlayerCache, Store, Titles}

  require Logger

  # Timed titles (CharacterTitle lifeTimeSeconds) count down once a minute.
  @title_tick_ms 60_000

  defstruct [:engine, :connection, :monitor, :zone, :guid, :timer, :ticked_at]

  # Client API

  @doc """
  Start the tracker for `character` (a map with `:id, :name, :level, :race,
  :class, :faction_id, :active_path, :world_id, :world_zone_id`) whose client
  is `connection`.
  """
  def start_link(%{character: %{id: id}} = args) do
    GenServer.start_link(__MODULE__, args, name: via(id))
  end

  @doc false
  def via(character_id), do: {:via, Registry, {BezgelorWorld.Progress.Registry, character_id}}

  # Server

  @impl true
  def init(%{character: character, connection: connection}) do
    Logger.metadata(character_id: character.id, character: character.name)
    loaded = Store.impl().load(character.id)

    engine =
      Engine.new(
        character.id,
        character.name,
        Map.take(character, [:level, :race, :class, :faction_id, :active_path, :world_id, :world_zone_id]),
        loaded
      )

    monitor = if is_pid(connection), do: Process.monitor(connection)
    BezgelorWorld.Progress.ReputationCache.put(character.id, engine.reputation)
    PlayerCache.put(character.id, PlayerCache.facts(engine))

    state =
      schedule(%__MODULE__{
        engine: engine,
        connection: connection,
        monitor: monitor,
        ticked_at: System.monotonic_time(:second)
      })

    Logger.info(
      "[Progress] Tracker started: #{map_size(engine.achievements.rows)} achievements " <>
        "(#{Achievements.points(engine.achievements)} points), #{Titles.owned_count(engine.titles)} titles, " <>
        "#{map_size(engine.reputation)} reputations"
    )

    # Level achievements for a character that was already past the level when
    # this system started counting (idempotent: a completed one stays complete).
    if is_integer(character[:level]), do: send(self(), {:progress, {:level, character.level}})

    {:ok, state}
  end

  @impl true
  def handle_info({:progress, {:item_use_completed, entry}}, state) do
    # The point-item transaction already saved the hidden achievement and
    # the item path sent its update. Only reconcile the tracker's live facts.
    %{rows: rows} = Achievements.new([entry])
    engine = state.engine
    engine = update_in(engine.achievements.rows, &Map.merge(&1, rows))
    cache(state.engine, engine)
    {:noreply, %{state | engine: engine}}
  end

  def handle_info({:progress, event}, state) do
    started = System.monotonic_time()

    try do
      {engine, effects} = Engine.handle(state.engine, event, DateTime.utc_now() |> DateTime.truncate(:second))
      run(effects, state)
      cache(state.engine, engine)
      # What a member does advances the guild's achievements too.
      BezgelorWorld.Guild.Manager.member_event(state.engine.character_id, event)

      :telemetry.execute(
        [:bezgelor, :progress, :event],
        %{duration: System.monotonic_time() - started, effects: length(effects)},
        %{kind: kind(event)}
      )

      {:noreply, schedule(%{state | engine: engine})}
    rescue
      # A bad event (or data row) must not end the player's progression: the
      # state stays as it was and the next event is handled normally.
      error ->
        Logger.error("[Progress] Event #{inspect(event)} failed: #{Exception.format(:error, error, __STACKTRACE__)}")
        :telemetry.execute([:bezgelor, :progress, :error], %{count: 1}, %{kind: kind(event)})
        {:noreply, state}
    end
  end

  def handle_info(:title_tick, state) do
    now = System.monotonic_time(:second)
    {engine, effects} = Engine.tick(state.engine, now - state.ticked_at, DateTime.utc_now())
    run(effects, state)
    cache(state.engine, engine)
    {:noreply, schedule(%{state | engine: engine, ticked_at: now, timer: nil})}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, %{monitor: ref} = state) do
    Logger.debug("[Progress] Connection gone; tracker stopping")
    {:stop, :normal, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  # Leave the Registry before the process ends, so a new tracker for the same
  # character (a relog) never finds this one.
  @impl true
  def terminate(_reason, state) do
    Registry.unregister(BezgelorWorld.Progress.Registry, state.engine.character_id)
    BezgelorWorld.Progress.ReputationCache.delete(state.engine.character_id)
    PlayerCache.delete(state.engine.character_id)
    :ok
  end

  @impl true
  def handle_cast({:attach_zone, zone, guid}, state), do: {:noreply, %{state | zone: zone, guid: guid}}
  def handle_cast(:detach_zone, state), do: {:noreply, %{state | zone: nil, guid: nil}}

  def handle_cast(:send_initial, state) do
    packet = %ServerAchievementList{
      achievements:
        for({id, row} <- Enum.sort(state.engine.achievements.rows), do: Achievements.client_entry(id, row))
    }

    if is_pid(state.connection) do
      send_to(state.connection, packet)
      send_lore(state.connection, state.engine.lore)
    end

    {:noreply, state}
  end

  @impl true
  def handle_call({:command, command}, _from, state) do
    {engine, result, effects} = Engine.command(state.engine, command, DateTime.utc_now() |> DateTime.truncate(:second))
    run(effects, state)
    cache(state.engine, engine)
    {:reply, result, schedule(%{state | engine: engine})}
  end

  def handle_call(:state, _from, state), do: {:reply, state.engine, state}

  # A zone/connection is told through effects; the tracker only supplies its identity.
  # The zones read the amounts from Progress.ReputationCache (faction checks) and the
  # achievements, titles and tradeskill tiers from Progress.PlayerCache (player units).
  defp cache(old, engine) do
    if old.reputation != engine.reputation, do: BezgelorWorld.Progress.ReputationCache.put(engine.character_id, engine.reputation)
    PlayerCache.put(engine.character_id, PlayerCache.facts(engine))
  end

  defp run(effects, state) do
    engine = state.engine

    Effects.run(effects, %{
      character_id: engine.character_id,
      name: engine.name,
      connection: state.connection,
      zone: state.zone,
      guid: state.guid
    })
  end

  # (Re)arm the title countdown while a timed title is owned.
  defp schedule(%{timer: nil} = state) do
    if Titles.timed?(state.engine.titles),
      do: %{state | timer: Process.send_after(self(), :title_tick, @title_tick_ms)},
      else: state
  end

  defp schedule(state), do: state

  # What the client holds of lore and exploration at login (NexusForever
  # DatacubeManager.SendInitialPackets, ZoneMapManager.SendInitialPackets): the
  # datacube sets, the archive's articles and the revealed zone maps.
  defp send_lore(connection, lore) do
    send_to(connection, BezgelorWorld.Lore.Datacubes.list_packet(lore.datacubes))
    Enum.each(BezgelorWorld.Lore.Archive.list_packets(lore.archive), &send_to(connection, &1))
    Enum.each(BezgelorWorld.Lore.ZoneMap.packets(lore.zone_map), &send_to(connection, &1))
  end

  defp kind(event) when is_tuple(event), do: elem(event, 0)
  defp kind(event), do: event

  defp send_to(pid, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    Connection.send_packet(pid, module.opcode(), PacketWriter.to_binary(writer))
  end
end
