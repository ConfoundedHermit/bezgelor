defmodule BezgelorWorld.Zone.ScriptHooks do
  @moduledoc """
  Runs zone scripts (`BezgelorWorld.Script`) inside a zone instance: loads the
  scripts bound to the zone, its creatures, quests, spells and public events;
  turns zone events into hooks; and carries out the actions the hooks return
  (`BezgelorWorld.Script.Actions`).

  The zone calls one function per event, each taking the zone state and an
  `effect` function and returning the new zone state:

    * `zone_loaded/2` (after the static spawns), `reloaded/2`
    * `player_entered/4`, `player_logout/3`, `player_removed/3`,
      `player_died/3`, `zone_entered/4`
    * `creatures_ticked/4` (combat transitions, range checks, `update`)
    * `creature_damaged/6` (enter combat, `on_damaged`, health phases, death)
    * `quests_changed/5`, `spell_cast/5`
    * `timer/6` (a script timer fired), `cinematic_state/4` (ClientCinematicState)
    * `call/3` (the portal and tests: list, errors, actions, state, trigger)

  Actions that need the zone's own machinery come back through `effect`
  (applied at once, in order): `{:creature_cast, guid, request}`,
  `{:player_cast, guid, request}`, `{:introduce_creature, guid}`,
  `{:quest_advance, player, objective_id, amount}`, `{:quest_objective,
  player, type, data, amount}`, `{:damage, target, amount, source}`,
  `{:award, player, achievement_id}`.
  Everything else (creature state, packets, timers, cinematics, public event
  records) is done here.

  Logging is tagged `[Script]`; telemetry is `[:bezgelor, :script, ...]`.
  """

  require Logger

  alias BezgelorCore.{AI, Entity}
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.{Cinematic, CreatureViewers}
  alias BezgelorWorld.Script.{Actions, Context}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Scripts}

  @max_depth 8
  # NF WorldEntity.NpcSay / NpcYell ranges; ChatChannelType NPCSay, NPCYell, NPCWhisper
  @say_range 155.0
  @yell_range 310.0
  @npc_say 20
  @npc_yell 21
  @npc_whisper 22
  # Stat InterruptArmour; StandState State0 (closed) / State1 (open)
  @stat_interrupt_armor 21
  # Property BaseHealth; the damage-dealt multipliers DamageCalculator reads (140 + damageType: Physical 1, Tech 2, Magic 3)
  @property_base_health 7
  @property_interrupt_armor_threshold 44
  @damage_dealt_properties [141, 142, 143]
  @door_closed 3
  @door_open 4
  # ClientCinematicState: Ended
  @cinematic_ended 3
  # A cinematic the client never reported finished is over this long after its end.
  @cinematic_grace_ms 15_000
  @visible_range 200.0

  @type effect :: (map(), tuple() -> map())

  # -- state ---------------------------------------------------------------------------

  @doc "The zone's script runtime (`BezgelorWorld.Zone.Scripts`)."
  def scripts(state), do: Map.get(state, :scripts) || Scripts.new()

  defp put(state, %Scripts{} = s), do: Map.put(state, :scripts, s)

  # -- zone lifecycle ------------------------------------------------------------------

  @doc """
  The zone's static spawns are loaded: load its map scripts, its quest, spell
  and player scripts, and the scripts of creatures with bound Creature2 ids.
  `zone_data[:scripts]` (a list of `{type, ids, module, args}`) replaces the
  registry's bindings (tests).
  """
  def zone_loaded(state, effect) do
    override = get_in(state, [:zone_data, :scripts])
    state = put(state, Scripts.new(override))
    s = scripts(state)

    state =
      Enum.reduce(Scripts.bindings(s, :map, state.zone_id), state, fn {module, args}, state ->
        load(state, map_key(module, args), :map, module, args, nil, effect)
      end)

    state = load_global(state, :player, [:all], effect)
    state = load_global(state, :quest, scripts(state) |> Scripts.bound_ids(:quest), effect)
    state = load_global(state, :spell, scripts(state) |> Scripts.bound_ids(:spell), effect)

    creature_ids = Scripts.bound_ids(scripts(state), :creature)

    state =
      if MapSet.size(creature_ids) == 0 do
        state
      else
        state.zone_creatures
        |> Creatures.list()
        |> Enum.filter(&MapSet.member?(creature_ids, &1.entity.creature_id))
        |> Enum.reduce(state, fn c, state ->
          attach_creature(state, c.entity.guid, c.entity.creature_id, effect)
        end)
      end

    count = map_size(scripts(state).instances)

    if count > 0,
      do:
        Logger.info(
          "[Script] Zone #{state.zone_id}/#{state.instance_id}: #{count} scripts loaded",
          zone_id: state.zone_id
        )

    state
  end

  # A map script's key: its module, and its args' slug when one module is bound
  # several times to a world (the world bosses of one continent).
  defp map_key(module, %{slug: slug}), do: {:map, module, slug}
  defp map_key(module, _args), do: {:map, module, nil}

  defp load_global(state, type, ids, effect) do
    Enum.reduce(ids, state, fn id, state ->
      Enum.reduce(Scripts.bindings(scripts(state), type, id), state, fn {module, args}, state ->
        key = if type == :player, do: {:player, module}, else: {type, id, module}
        load(state, key, type, module, args, if(type == :player, do: nil, else: id), effect)
      end)
    end)
  end

  @doc """
  Scripts were reloaded (`BezgelorWorld.Script.Registry.reload/0`): map
  scripts newly bound to this world load, unbound ones unload, specs are
  refreshed, scripts of creatures with newly bound ids attach, and every
  disabled instance is enabled again.
  """
  def reloaded(state, effect) do
    s = scripts(state)
    bindings = Scripts.bindings(s, :map, state.zone_id)
    bound = MapSet.new(bindings, fn {m, args} -> map_key(m, args) end)
    loaded = Scripts.keys(s, :map)

    state =
      Enum.reduce(Enum.reject(loaded, &MapSet.member?(bound, &1)), state, &unload(&2, &1, effect))

    state =
      Enum.reduce(bindings, state, fn {module, args}, state ->
        key = map_key(module, args)

        if key in loaded,
          do: put(state, Scripts.update(scripts(state), key, &%{&1 | args: args})),
          else: load(state, key, :map, module, args, nil, effect)
      end)

    # Data-driven creature specs may have changed.
    state =
      put(
        state,
        Enum.reduce(Map.keys(scripts(state).instances), scripts(state), fn
          {:creature, guid, module} = key, s ->
            with %{entity: %{creature_id: cid}} <- state.zone_creatures.creatures[guid],
                 {^module, args} <-
                   Enum.find(Scripts.bindings(s, :creature, cid), &(elem(&1, 0) == module)) do
              Scripts.update(s, key, &%{&1 | args: args})
            else
              _ -> s
            end

          _, s ->
            s
        end)
      )

    creature_ids = Scripts.bound_ids(scripts(state), :creature)

    state =
      state.zone_creatures
      |> Creatures.list()
      |> Enum.filter(
        &(MapSet.member?(creature_ids, &1.entity.creature_id) and
            Scripts.creature_keys(scripts(state), &1.entity.guid) == [])
      )
      |> Enum.reduce(state, fn c, state ->
        attach_creature(state, c.entity.guid, c.entity.creature_id, effect)
      end)

    put(state, Scripts.enable_all(scripts(state)))
  end

  # -- players -----------------------------------------------------------------------

  @doc "A player entered the zone (`login?`: not a teleport): map on_add_to_map, player on_login."
  def player_entered(state, guid, login?, effect) do
    case player_view(state, guid) do
      nil ->
        state

      player ->
        state
        |> fire_type(:map, :on_add_to_map, [player], effect)
        |> fire_type(:public_event, :on_add_to_map, [player], effect)
        |> then(&if(login?, do: fire_type(&1, :player, :on_login, [player], effect), else: &1))
    end
  end

  @doc "A player logged out or its connection dropped (not a teleport): player on_logout."
  def player_logout(state, guid, effect) do
    case player_view(state, guid) do
      nil -> state
      player -> fire_type(state, :player, :on_logout, [player], effect)
    end
  end

  @doc "A player is leaving the zone (any reason): map on_remove_from_map; its cinematic queue goes."
  def player_removed(state, guid, effect) do
    s = scripts(state)
    state = put(state, %{s | cinematics: Map.delete(s.cinematics, guid)})

    case player_view(state, guid) do
      nil ->
        state

      player ->
        state
        |> fire_type(:map, :on_remove_from_map, [player], effect)
        |> fire_type(:public_event, :on_remove_from_map, [player], effect)
        |> forget_in_range(guid)
    end
  end

  @doc """
  Load a script instance on demand under `key` (a path holdout:
  `{:path_holdout, mission_id}`), as a map-type instance so it sees the map
  hooks (unit deaths, players leaving); `owner` is a unit guid or nil.
  """
  def start(state, key, module, args, owner, effect),
    do: load(state, key, :map, module, args, owner, effect)

  @doc "Unload an on-demand instance (no-op when it isn't loaded)."
  def stop(state, key, effect), do: unload(state, key, effect)

  @doc "Is an instance loaded under `key`?"
  def running?(state, key), do: Scripts.get(scripts(state), key) != nil

  @doc "Fire a hook on one instance (on-demand scripts: `on_signal`)."
  def signal(state, key, name, data, effect),
    do: fire(state, key, :on_signal, [name, data], effect)

  @doc "A player died: player on_death, map on_unit_death."
  def player_died(state, guid, killer, effect) do
    case player_view(state, guid) do
      nil ->
        state

      player ->
        state
        |> fire_type(:player, :on_death, [player, killer], effect)
        |> fire_type(:map, :on_unit_death, [player, killer], effect)
    end
  end

  @doc """
  A battleground's state changed (`:initialized`, `:preparation`, `:in_progress`,
  `:finished`, or `:time_expired` when the clock ran out): the map scripts'
  `on_pvp_match_state/2` (NF `IContentPvpMapScript.OnPvpMatchState`).
  """
  def pvp_state(state, new_state, effect),
    do: fire_type(state, :map, :on_pvp_match_state, [new_state], effect)

  @doc "The match is over (`winner` 0, 1 or `:draw`): `on_pvp_match_finish/3` (NF `OnPvpMatchFinish`)."
  def pvp_finish(state, winner, reason, effect),
    do: fire_type(state, :map, :on_pvp_match_finish, [winner, reason], effect)

  @doc "ClientZoneChange: map and player on_enter_zone (NF IWorldEntityScript.OnEnterZone)."
  def zone_entered(state, guid, world_zone_id, effect) do
    case player_view(state, guid) do
      nil ->
        state

      player ->
        state
        |> fire_type(:map, :on_enter_zone, [player, world_zone_id], effect)
        |> fire_type(:player, :on_enter_zone, [player, world_zone_id], effect)
    end
  end

  # -- creatures ---------------------------------------------------------------------

  @doc """
  After the creature tick: combat transitions of scripted creatures
  (`on_enter_combat`, `on_threat_add/remove`, `on_evade`, `on_reset`), range
  checks (`on_enter_range` / `on_exit_range`) and `update`.
  """
  def creatures_ticked(state, elapsed_ms, now, effect) do
    s = scripts(state)

    state =
      if map_size(s.creature_keys) == 0,
        do: state,
        else: Enum.reduce(Map.keys(s.creature_keys), state, &sync_creature(&2, &1, now, effect))

    Enum.reduce(Map.values(scripts(state).instances), state, fn
      %{update?: true, disabled: false, key: key}, state ->
        fire(state, key, :update, [elapsed_ms], effect)

      _, state ->
        state
    end)
  end

  # Fire the combat transitions of creature `guid` since we last looked, and
  # its range checks.
  defp sync_creature(state, guid, now, effect) do
    s = scripts(state)
    keys = Scripts.creature_keys(s, guid)
    creature = state.zone_creatures.creatures[guid]

    case {keys, creature} do
      {[], _} ->
        state

      {_, nil} ->
        state

      {keys, %{ai: ai} = creature} ->
        # A creature whose state and threat are what we recorded has no transition to fire and
        # nothing to record: skip the rest without building its threat set. Exact, see `unchanged?/2`.
        state =
          if unchanged?(Map.get(s.seen, guid), ai),
            do: state,
            else: transitions(state, s, guid, keys, creature, ai, effect)

        range_check(state, guid, keys, now, effect)
    end
  end

  # True when the creature's AI state and the keys of its threat table equal the recorded `{state, threat}`.
  # Then the transition code below would fire nothing (every hook it fires needs the state or the threat to
  # differ from the record: enter combat needs `old_state not :combat` and `state :combat`, evade and reset need
  # `old_state :combat` or `:evade` and a different state, threat add/remove need a changed threat set) and would
  # write the same `{state, threat}` back. No record (nil) is not unchanged: the first look writes it.
  defp unchanged?({old_state, old_threat}, %{state: old_state, threat_table: table}) do
    table = table || %{}

    map_size(table) == MapSet.size(old_threat) and
      Enum.all?(table, fn {guid, _} -> MapSet.member?(old_threat, guid) end)
  end

  defp unchanged?(_seen, _ai), do: false

  defp transitions(state, s, guid, keys, creature, ai, effect) do
    threat = MapSet.new(Map.keys(ai.threat_table || %{}))
    {old_state, old_threat} = Map.get(s.seen, guid, {:idle, MapSet.new()})
    state = put(state, %{s | seen: Map.put(s.seen, guid, {ai.state, threat})})

    hooks =
      cond do
        old_state not in [:combat, :dead] and ai.state == :combat ->
          target = ai.target_guid || threat |> MapSet.to_list() |> List.first()
          [{:on_enter_combat, [target]}]

        old_state == :combat and ai.state == :evade ->
          [{:on_evade, []}]

        # Evaded and already home within one tick (it lost combat where it started).
        old_state == :combat and ai.state not in [:combat, :evade, :dead] ->
          [{:on_evade, []}, {:on_reset, []}]

        old_state == :evade and ai.state not in [:evade, :combat, :dead] ->
          [{:on_reset, []}]

        true ->
          []
      end

    threat_hooks =
      if ai.state == :combat and old_state == :combat do
        for(g <- MapSet.difference(threat, old_threat), do: {:on_threat_add, [g]}) ++
          for g <- MapSet.difference(old_threat, threat), do: {:on_threat_remove, [g]}
      else
        []
      end

    state =
      Enum.reduce(hooks ++ threat_hooks, state, fn {hook, args}, state ->
        Enum.reduce(keys, state, &fire(&2, &1, hook, args, effect))
      end)

    # (the map hears of a reset too: an instance's script takes the boss away and opens its fight again)
    if Enum.any?(hooks, &match?({:on_evade, _}, &1)),
      do: fire_type(state, :map, :on_unit_evade, [Context.creature_view(creature)], effect),
      else: state
  end

  defp range_check(state, guid, keys, now, effect) do
    Enum.reduce(keys, state, fn key, state ->
      case Scripts.get(scripts(state), key) do
        %{range: range, in_range: was} when is_number(range) ->
          creature = state.zone_creatures.creatures[guid]

          # No one was in range and no one can be now: the full check below would store an empty set
          # (already stored) and fire nothing. Exact, see `nobody_near?/4`.
          if creature != nil and MapSet.size(was) == 0 and
               nobody_near?(state, CreatureCombat.current_position(creature, now), range) do
            state
          else
            range_check_full(state, guid, key, range, was, now, effect)
          end

        _ ->
          state
      end
    end)
  end

  # True only when no player can be within `range` of `position`: a player is rejected when one axis of
  # its offset exceeds `range` by more than 1e-9 relative plus 1e-9 absolute (the distance is the root of the
  # sum of squares, so it is at least that axis offset less a rounding error of about 1e-15 relative: far
  # inside the margin, hence the exact test `distance <= range` is false too). Anything that is not a plain
  # player with a coordinate triple is not rejected, and the caller then runs the full check. Dead players are
  # not skipped here (the full check ignores them) so the bound stays a pure subset test.
  defp nobody_near?(state, {x, y, z}, range)
       when is_number(x) and is_number(y) and is_number(z) do
    bound = range * (1.0 + 1.0e-9) + 1.0e-9

    Enum.all?(state.player_info, fn
      {pg, %{}} ->
        case state.entities[pg] do
          %Entity{position: {px, py, pz}}
          when is_number(px) and is_number(py) and is_number(pz) ->
            abs(px - x) > bound or abs(py - y) > bound or abs(pz - z) > bound

          %Entity{} ->
            false

          # (not an entity: the full check skips it too)
          _ ->
            true
        end

      _ ->
        true
    end)
  end

  defp nobody_near?(_state, _position, _range), do: false

  defp range_check_full(state, guid, key, range, was, now, effect) do
    with %{entity: _} = c <- Creatures.get(state.zone_creatures, guid, now) do
      position = c.entity.position

      now_in =
        for {pg, %{}} <- state.player_info,
            %Entity{position: pp, health: h} <- [state.entities[pg]],
            (h || 0) > 0,
            Context.distance(pp, position) <= range,
            into: MapSet.new(),
            do: pg

      state = put(state, Scripts.update(scripts(state), key, &%{&1 | in_range: now_in}))

      state =
        Enum.reduce(MapSet.difference(now_in, was), state, fn pg, state ->
          fire(state, key, :on_enter_range, [player_view(state, pg)], effect)
        end)

      Enum.reduce(MapSet.difference(was, now_in), state, fn pg, state ->
        case player_view(state, pg) do
          nil -> state
          p -> fire(state, key, :on_exit_range, [p], effect)
        end
      end)
    else
      _ -> state
    end
  end

  defp forget_in_range(state, player_guid) do
    s = scripts(state)

    instances =
      Map.new(s.instances, fn {k, i} ->
        {k, %{i | in_range: MapSet.delete(i.in_range, player_guid)}}
      end)

    put(state, %{s | instances: instances})
  end

  @doc """
  A creature took damage (`result` from `Zone.Creatures.damage/5`): its
  scripts see the combat transition first, then `on_damaged`; on a kill,
  `on_death` and the map's `on_unit_death`. A script-spawned creature that
  doesn't respawn unloads its scripts after dying.
  """
  def creature_damaged(state, guid, attacker, amount, result, effect) do
    s = scripts(state)
    keys = Scripts.creature_keys(s, guid)
    killed? = match?({:ok, :killed, _}, result)
    map_keys = Scripts.keys(s, :map)

    cond do
      keys == [] and not (killed? and map_keys != []) ->
        state

      true ->
        now = System.monotonic_time(:millisecond)
        state = if keys != [], do: sync_creature(state, guid, now, effect), else: state

        state =
          case result do
            {:ok, _, _} ->
              Enum.reduce(keys, state, &fire(&2, &1, :on_damaged, [attacker, amount], effect))

            _ ->
              state
          end

        if killed?, do: creature_died(state, guid, attacker, keys, effect), else: state
    end
  end

  defp creature_died(state, guid, killer, keys, effect) do
    state = Enum.reduce(keys, state, &fire(&2, &1, :on_death, [killer], effect))

    state =
      case state.zone_creatures.creatures[guid] do
        nil -> state
        c -> fire_type(state, :map, :on_unit_death, [Context.creature_view(c), killer], effect)
      end

    s = scripts(state)
    state = put(state, %{s | seen: Map.put(s.seen, guid, {:dead, MapSet.new()})})

    case state.zone_creatures.creatures[guid] do
      %{spawn_def: %{respawn_time_ms: 0}} ->
        Enum.reduce(Scripts.creature_keys(scripts(state), guid), state, &unload(&2, &1, effect))

      _ ->
        state
    end
  end

  defp attach_creature(state, guid, creature_id, effect) do
    Enum.reduce(Scripts.bindings(scripts(state), :creature, creature_id), state, fn {module, args},
                                                                                    state ->
      key = {:creature, guid, module}

      state
      |> load(key, :creature, module, args, guid, effect)
      |> fire(key, :on_add_to_map, [], effect)
    end)
  end

  # -- quests and spells ---------------------------------------------------------------

  @doc """
  A player's quest log changed: for quests with scripts,
  `on_quest_state_change` (QuestState numbers, nil when not in the log) and
  `on_objective_update` per changed objective.
  """
  def quests_changed(state, guid, old_log, new_log, effect) do
    state
    |> map_quests_changed(guid, old_log, new_log, effect)
    |> quest_scripts_changed(guid, old_log, new_log, effect)
  end

  # Map scripts that define the quest hooks (the tutorials) hear every quest of
  # their zone's players (an extension of NF, whose map scripts have none).
  defp map_quests_changed(state, guid, old_log, new_log, effect) do
    keys =
      for {:map, module, _} = key <- Scripts.keys(scripts(state), :map),
          function_exported?(module, :on_quest_state_change, 5) or
            function_exported?(module, :on_objective_update, 5),
          do: key

    if keys == [] or old_log == new_log do
      state
    else
      old_quests = (old_log && old_log.quests) || %{}
      new_quests = (new_log && new_log.quests) || %{}
      ids = Map.keys(new_quests) ++ Map.keys(old_quests)

      ids
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.reduce(state, fn quest_id, state ->
        old = Map.get(old_quests, quest_id)
        new = Map.get(new_quests, quest_id)

        if old == new or player_view(state, guid) == nil do
          state
        else
          Enum.reduce(keys, state, fn {:map, module, _} = key, state ->
            state =
              if (old && old.state) != (new && new.state) and
                   function_exported?(module, :on_quest_state_change, 5),
                 do:
                   fire(
                     state,
                     key,
                     :on_quest_state_change,
                     [player_view(state, guid), quest_id, new && new.state, old && old.state],
                     effect
                   ),
                 else: state

            if function_exported?(module, :on_objective_update, 5) do
              old_objectives = (old && old.objectives) || []

              ((new && new.objectives) || [])
              |> Enum.with_index()
              |> Enum.reduce(state, fn {progress, index}, state ->
                if Enum.at(old_objectives, index) != progress,
                  do:
                    fire(
                      state,
                      key,
                      :on_objective_update,
                      [player_view(state, guid), quest_id, index, progress],
                      effect
                    ),
                  else: state
              end)
            else
              state
            end
          end)
        end
      end)
    end
  end

  defp quest_scripts_changed(state, guid, old_log, new_log, effect) do
    s = scripts(state)

    if Scripts.any?(s, :quest) and old_log != new_log do
      Enum.reduce(Scripts.bound_ids(s, :quest), state, fn quest_id, state ->
        old = quest_of(old_log, quest_id)
        new = quest_of(new_log, quest_id)

        if old == new do
          state
        else
          player = player_view(state, guid)
          keys = for {:quest, ^quest_id, _} = k <- Map.keys(scripts(state).instances), do: k

          state =
            if (old && old.state) != (new && new.state),
              do:
                Enum.reduce(
                  keys,
                  state,
                  &fire(
                    &2,
                    &1,
                    :on_quest_state_change,
                    [player, quest_id, new && new.state, old && old.state],
                    effect
                  )
                ),
              else: state

          old_objectives = (old && old.objectives) || []
          new_objectives = (new && new.objectives) || []

          new_objectives
          |> Enum.with_index()
          |> Enum.reduce(state, fn {progress, index}, state ->
            if Enum.at(old_objectives, index) != progress,
              do:
                Enum.reduce(
                  keys,
                  state,
                  &fire(&2, &1, :on_objective_update, [player, quest_id, index, progress], effect)
                ),
              else: state
          end)
        end
      end)
    else
      state
    end
  end

  defp quest_of(%{quests: quests}, id), do: Map.get(quests, id)
  defp quest_of(_, _id), do: nil

  @doc """
  A player activated (`:activate`: ClientActivateUnitCast, `:plain`:
  ClientActivateUnit), interacted with (`:interact`) or, with a Scientist's
  scanbot, scanned (`:scan`, `Zone.PathHooks`) creature unit
  `unit_id`: `on_activate(player, unit, kind, ctx)` of the zone's map scripts
  and of the unit's own scripts (an extension of NF: projectors, terminals and
  other scripted objects). A scan reaches the unit's own scripts only: a map
  script's `on_activate` takes every use of its units for a click (an
  adventure's control points), and a scan is not one.
  """
  def unit_used(state, guid, kind, unit_id, effect) do
    s = scripts(state)

    map_keys =
      for {:map, module, _} = key <- Scripts.keys(s, :map),
          kind != :scan,
          function_exported?(module, :on_activate, 4),
          do: key

    unit_keys =
      for {:creature, ^unit_id, module} = key <- Map.keys(s.instances),
          function_exported?(module, :on_activate, 4),
          do: key

    with [_ | _] = keys <- map_keys ++ unit_keys,
         %{} = player <- player_view(state, guid),
         %{} = unit <- player_view_of_creature(state, unit_id) do
      Enum.reduce(keys, state, &fire(&2, &1, :on_activate, [player, unit, kind], effect))
    else
      _ -> state
    end
  end

  @doc """
  A creature's spell executed (`{:spell_success, spell4_id, hit}` from its
  caster, proxies included): telemetry `[:bezgelor, :script, :creature_spell]`
  (`%{hits: n}`; zone, caster, creature id, spell and the units hit: the
  encounter simulator counts which mechanics hit whom from it), then the
  caster's scripts' `on_spell_hit(spell4_id, hit, ctx)` and the map scripts'
  `on_creature_spell(caster, spell4_id, hit, ctx)` (challenges such as
  "nobody hit by Lightning Strike").
  """
  def creature_spell(state, guid, spell4_id, hit, effect) do
    creature = state.zone_creatures.creatures[guid]

    :telemetry.execute([:bezgelor, :script, :creature_spell], %{hits: length(hit)}, %{
      zone_id: state.zone_id,
      instance_id: Map.get(state, :instance_id),
      caster: guid,
      creature_id: creature && creature.entity.creature_id,
      spell4_id: spell4_id,
      hit: hit
    })

    s = scripts(state)
    keys = Scripts.creature_keys(s, guid)
    map_keys = Scripts.keys(s, :map)

    if keys == [] and map_keys == [] do
      state
    else
      state = Enum.reduce(keys, state, &fire(&2, &1, :on_spell_hit, [spell4_id, hit], effect))

      case creature do
        %{entity: _} = c ->
          fire_type(
            state,
            :map,
            :on_creature_spell,
            [Context.creature_view(c), spell4_id, hit],
            effect
          )

        _ ->
          state
      end
    end
  end

  @doc """
  A creature's cast ran to its end (`{:spell_completed, spell4_id, hit}` from its
  caster: the last execution of a single cast, a channel or a multiphase cast ran,
  nothing interrupted it): telemetry `[:bezgelor, :script, :creature_cast_completed]`,
  then the creature's scripts' `on_cast_completed(spell4_id, hit, ctx)`.

  This, not `on_spell_hit`, is the hook for "the cast bar ran out": a multiphase
  spell executes its first phase when the cast starts, a channel on every pulse, and
  both can still be interrupted after that.
  """
  def creature_cast_completed(state, guid, spell4_id, hit, effect) do
    creature = state.zone_creatures.creatures[guid]

    :telemetry.execute([:bezgelor, :script, :creature_cast_completed], %{hits: length(hit)}, %{
      zone_id: state.zone_id,
      instance_id: Map.get(state, :instance_id),
      caster: guid,
      creature_id: creature && creature.entity.creature_id,
      spell4_id: spell4_id,
      hit: hit
    })

    case Scripts.creature_keys(scripts(state), guid) do
      [] ->
        state

      keys ->
        Enum.reduce(keys, state, &fire(&2, &1, :on_cast_completed, [spell4_id, hit], effect))
    end
  end

  @doc """
  A creature's cast was interrupted (crowd control got through its interrupt
  armor): its scripts' `on_interrupted(spell4_ids, ctx)` with the Spell4 ids of
  the casts that stopped (a Static Wave or a Tempest that will not complete).
  """
  def creature_interrupted(state, _guid, [], _effect), do: state

  def creature_interrupted(state, guid, spell4_ids, effect) do
    case Scripts.creature_keys(scripts(state), guid) do
      [] -> state
      keys -> Enum.reduce(keys, state, &fire(&2, &1, :on_interrupted, [spell4_ids], effect))
    end
  end

  @doc "Is a spell script bound to `spell4_id` loaded in this zone?"
  def spell_scripted?(state, spell4_id) do
    s = scripts(state)
    Scripts.any?(s, :spell) and MapSet.member?(Scripts.bound_ids(s, :spell), spell4_id)
  end

  @doc "A player's cast of `spell4_id` executed: the spell's scripts' `on_cast`."
  def spell_cast(state, caster, spell4_id, hit, effect) do
    s = scripts(state)

    if Scripts.any?(s, :spell) and MapSet.member?(Scripts.bound_ids(s, :spell), spell4_id) do
      keys = for {:spell, ^spell4_id, _} = k <- Map.keys(s.instances), do: k
      Enum.reduce(keys, state, &fire(&2, &1, :on_cast, [caster, spell4_id, hit], effect))
    else
      state
    end
  end

  # -- timers, cinematics, portal ------------------------------------------------------

  @doc "A script timer fired (`{:script_timer, key, name, token, data}`); stale ones are ignored."
  def timer(state, key, name, token, data, effect) do
    case Scripts.take_timer(scripts(state), key, name, token) do
      {:ok, s} -> state |> put(s) |> fire(key, :on_timer, [name, data], effect)
      :stale -> state
    end
  end

  @doc """
  ClientCinematicState: on Ended (3) the map scripts hear `on_cinematic_end(player, cinematic)` for
  the cinematic that was playing, then the player's next queued cinematic plays (NF CinematicManager).
  """
  def cinematic_state(state, guid, client_state, effect) do
    Logger.debug("[Script] Player #{guid} cinematic state #{client_state}")

    if client_state == @cinematic_ended do
      s = scripts(state)

      case Map.get(s.cinematics, guid) do
        %{queue: queue} = entry ->
          state =
            put(state, %{
              s
              | cinematics:
                  Map.put(s.cinematics, guid, %{current: nil, queue: Enum.drop(queue, 1)})
            })

          state =
            case entry do
              %{current: {module, _started, _duration}} ->
                fire_type(state, :map, :on_cinematic_end, [guid, module], effect)

              _ ->
                state
            end

          case queue do
            [next | _] -> play_cinematic(state, guid, next)
            [] -> state
          end

        nil ->
          state
      end
    else
      state
    end
  end

  @doc """
  Portal and test requests: `:list` (loaded instances), `:errors`, `:log`
  (recent actions), `{:state, key_id}`, `:public_events`, `{:trigger, key_id,
  hook, args}` (call a hook as if the event happened; `args` without the
  context), `{:hold_timers, key_id, min_ms}` / `{:release_timers, key_id}`
  (cancel an instance's timers of `min_ms` or more and keep it from starting
  such timers, so a test can drive its hooks by hand). Returns `{reply, state}`.
  """
  def call(state, request, effect) do
    s = scripts(state)

    case request do
      :list ->
        {Scripts.summary(s), state}

      :errors ->
        {Scripts.errors(s), state}

      :log ->
        {Scripts.log(s), state}

      :public_events ->
        {BezgelorWorld.Zone.PublicEvents.summaries(state), state}

      {:state, id} ->
        case Scripts.key_from_id(s, id) do
          nil -> {{:error, :not_found}, state}
          key -> {{:ok, Scripts.get(s, key).state}, state}
        end

      {:trigger, id, hook, args} when is_atom(hook) and is_list(args) ->
        key = Scripts.key_from_id(s, id) || if(is_tuple(id) and Scripts.get(s, id) != nil, do: id)

        case key do
          nil ->
            {{:error, :not_found}, state}

          key ->
            Logger.info(
              "[Script] Triggered #{inspect(hook)} on #{Scripts.get(s, key).name} in zone #{state.zone_id}",
              zone_id: state.zone_id
            )

            :telemetry.execute([:bezgelor, :script, :trigger], %{count: 1}, %{
              hook: hook,
              zone_id: state.zone_id
            })

            {:ok, fire(state, key, hook, args, effect)}
        end

      # Hold or release a script instance's timers (tests that fire hooks by hand).
      {:hold_timers, id, min_ms} when is_integer(min_ms) ->
        case Scripts.key_from_id(s, id) do
          nil -> {{:error, :not_found}, state}
          key -> {:ok, put(state, Scripts.hold_timers(s, key, min_ms))}
        end

      {:release_timers, id} ->
        case Scripts.key_from_id(s, id) do
          nil -> {{:error, :not_found}, state}
          key -> {:ok, put(state, Scripts.release_timers(s, key))}
        end

      # GM and portal aids (BezgelorWorld.Script.Commands).
      {:signal_maps, name, data} ->
        {:ok, fire_type(state, :map, :on_signal, [name, data], effect)}

      # A tester starts the instance at boss `n`: its events count what comes before (`Instances.BossStart`).
      # Its map scripts hear that each boss before it fell, in order; then the events count what is left.
      {:boss_start, n} ->
        difficulty =
          BezgelorWorld.Instances.Rules.difficulty_name(
            get_in(state, [:zone_data, :instance, :difficulty]) || 0
          )

        state =
          Enum.reduce(
            BezgelorWorld.Instances.BossStart.fallen(state.zone_id, n, difficulty),
            state,
            fn boss, state ->
              fire_type(state, :map, :on_unit_death, [boss, nil], effect)
            end
          )

        {count, state} = BezgelorWorld.Instances.BossStart.complete_before(state, n, effect)
        {{:ok, count}, state}

      {:cinematic, guid, module} ->
        {:ok, play_cinematic(state, guid, module)}

      # The real outcome: `{:ok, health_left, lost_pct}` (what was truly taken, as a share of the maximum),
      # or `{:error, :no_target | :invulnerable | :evading | :creature_dead}` when the hit is refused
      # (`Creatures.refusal/1`), so the GM's reply does not claim damage that was not dealt.
      {:damage_target, guid, pct} ->
        with target when is_integer(target) <- get_in(state.player_info, [guid, :target]),
             %{entity: %{max_health: max, health: before}} = c when is_integer(max) <-
               creature(state, target) do
          case Creatures.refusal(c) do
            nil ->
              state = effect.(state, {:damage, target, max(round(max * pct / 100), 1), guid})
              left = (creature(state, target) || %{entity: %{health: 0}}).entity.health
              {{:ok, left, Float.round(max((before || 0) - left, 0) * 100 / max, 1)}, state}

            reason ->
              {{:error, reason}, state}
          end
        else
          _ -> {{:error, :no_target}, state}
        end

      # `/c place near`: the zone's creatures within `radius` of the GM, nearest first (a unit the client cannot
      # select, a ring or an invisible unit, is picked from this list).
      {:place_near, guid, radius} ->
        case state.entities[guid] do
          %{position: {gx, gy, gz}} ->
            near =
              for {id, %{entity: %{position: {x, y, z}} = entity}} <-
                    state.zone_creatures.creatures,
                  d =
                    :math.sqrt(:math.pow(x - gx, 2) + :math.pow(y - gy, 2) + :math.pow(z - gz, 2)),
                  d <= radius,
                  do: %{
                    guid: id,
                    creature_id: entity.creature_id,
                    position: {x, y, z},
                    distance: d
                  }

            {{:ok, near |> Enum.sort_by(& &1.distance) |> Enum.take(40)}, state}

          _ ->
            {{:error, :no_player}, state}
        end

      # `/c place`: the GM's target, or the unit they picked (`pick`), is put somewhere (`:show`, `{:to, position, yaw}`,
      # `{:nudge, axis, by}`).
      {:place_target, guid, op} ->
        call(state, {:place_target, guid, op, nil}, effect)

      {:place_target, guid, op, pick} ->
        with target when is_integer(target) <- pick || get_in(state.player_info, [guid, :target]),
             %{entity: %{position: {x, y, z}} = entity} <- creature(state, target) do
          yaw = elem(entity.rotation || {0.0, 0.0, 0.0}, 0)

          {position, yaw} =
            case op do
              {:to, position, to_yaw} -> {position, to_yaw || yaw}
              {:nudge, :x, by} -> {{x + by, y, z}, yaw}
              {:nudge, :y, by} -> {{x, y + by, z}, yaw}
              {:nudge, :z, by} -> {{x, y, z + by}, yaw}
              {:nudge, :yaw, by} -> {{x, y, z}, yaw + by}
              _ -> {{x, y, z}, yaw}
            end

          {px, py, pz} = position
          look = {px - :math.sin(yaw), py, pz - :math.cos(yaw)}

          state =
            if op == :show,
              do: state,
              else:
                update_creatures(
                  state,
                  [target],
                  &CreatureCombat.script_pose(&1, [{0, position, look}], now())
                )

          {{:ok, %{guid: target, creature_id: entity.creature_id, position: position, yaw: yaw}},
           state}
        else
          _ -> {{:error, :no_target}, state}
        end

      # `/c script marks show`: a creature of `creature_id` (nil: the GM's target's) stands on each mark, facing as
      # it was marked, in place of those shown before; `marks hide` takes them away.
      {:marks_show, guid, creature_id, marks} ->
        target = get_in(state.player_info, [guid, :target])

        case creature_id || with(%{entity: %{creature_id: id}} <- creature(state, target), do: id) do
          id when is_integer(id) ->
            state = marks_hide(state, effect)
            before = MapSet.new(Map.keys(state.zone_creatures.creatures))

            state =
              Enum.reduce(marks, state, fn {position, yaw}, state ->
                spawn(state, :marks, id, position, %{yaw: yaw}, effect)
              end)

            shown =
              for unit <- Map.keys(state.zone_creatures.creatures),
                  not MapSet.member?(before, unit),
                  do: unit

            {{:ok, length(shown)}, Map.put(state, :mark_units, shown)}

          _ ->
            {{:error, :no_creature}, state}
        end

      :marks_hide ->
        {{:ok, length(Map.get(state, :mark_units) || [])}, marks_hide(state, effect)}

      _ ->
        {{:error, :bad_request}, state}
    end
  end

  defp marks_hide(state, effect) do
    (Map.get(state, :mark_units) || [])
    |> Enum.reduce(state, &despawn(&2, &1, effect))
    |> Map.put(:mark_units, [])
  end

  # -- loading and firing ----------------------------------------------------------------

  defp load(state, key, type, module, args, owner, effect) do
    s = Scripts.add(scripts(state), key, type, module, args, owner)
    state = put(state, s)

    :telemetry.execute([:bezgelor, :script, :loaded], %{count: 1}, %{
      module: module,
      type: type,
      zone_id: state.zone_id
    })

    Logger.debug("[Script] Loaded #{Scripts.get(s, key).name} (#{type}) in zone #{state.zone_id}")
    fire(state, key, :on_load, [], effect)
  end

  defp unload(state, key, effect) do
    case Scripts.get(scripts(state), key) do
      nil ->
        state

      instance ->
        state = fire(state, key, :on_unload, [], effect)
        s = Scripts.remove(scripts(state), key)

        s =
          case key do
            {:creature, guid, _} -> %{s | seen: Map.delete(s.seen, guid)}
            _ -> s
          end

        :telemetry.execute([:bezgelor, :script, :unloaded], %{count: 1}, %{
          module: instance.module,
          zone_id: state.zone_id
        })

        put(state, s)
    end
  end

  defp fire_type(state, type, hook, args, effect) do
    Enum.reduce(Scripts.keys(scripts(state), type), state, &fire(&2, &1, hook, args, effect))
  end

  @doc false
  # Call a hook of instance `key` and carry out its actions.
  def fire(state, key, hook, args, effect) do
    s = scripts(state)

    if s.depth >= @max_depth do
      Logger.warning(
        "[Script] #{hook} on #{inspect(key)} skipped: actions nested #{@max_depth} deep",
        zone_id: state.zone_id
      )

      state
    else
      {s, actions} = Scripts.invoke(s, key, hook, args, state)
      run(put(state, s), key, actions, effect)
    end
  end

  defp run(state, _key, [], _effect), do: state

  defp run(state, key, actions, effect) do
    s = scripts(state)
    state = put(state, %{s | depth: s.depth + 1})

    state =
      Enum.reduce(actions, state, fn action, state ->
        try do
          state = put(state, Scripts.log_action(scripts(state), key, action))

          if verb = Actions.verb(action),
            do:
              :telemetry.execute([:bezgelor, :script, :action], %{count: 1}, %{
                action: verb,
                zone_id: state.zone_id
              })

          apply_action(state, key, action, effect)
        catch
          kind, reason ->
            case Scripts.get(scripts(state), key) do
              nil ->
                state

              instance ->
                put(
                  state,
                  Scripts.failed(
                    scripts(state),
                    instance,
                    {:action, Actions.describe(action)},
                    kind,
                    reason,
                    __STACKTRACE__,
                    state
                  )
                )
            end
        end
      end)

    s = scripts(state)
    put(state, %{s | depth: max(s.depth - 1, 0)})
  end

  # -- actions ---------------------------------------------------------------------------

  defp apply_action(state, key, {:say, who, text}, _e),
    do: talk(state, key, who, text, @npc_say, @say_range)

  defp apply_action(state, key, {:yell, who, text}, _e),
    do: talk(state, key, who, text, @npc_yell, @yell_range)

  defp apply_action(state, key, {:whisper, who, player, text}, _e) do
    for guid <- units(state, key, who),
        %{} = c <- [creature(state, guid)],
        p <- units(state, key, player) do
      send_packet(state, p, %ServerChat{
        channel_type: @npc_whisper,
        from_name: c.entity.name || "",
        text: text(text),
        unit_id: guid
      })
    end

    state
  end

  # `{:touch, player, who}`: the player touched each unit of `who` (a caught challenge NPC).
  defp apply_action(state, key, {:touch, player, who}, effect) do
    for p <- units(state, key, player), unit <- units(state, key, who), reduce: state do
      state -> effect.(state, {:unit_touched, p, unit})
    end
  end

  defp apply_action(state, key, {:emote, who, emote_id}, _e) do
    for guid <- units(state, key, who),
        do: to_viewers(guid, %World.ServerEmote{emotes_id: emote_id, source_unit_id: guid})

    state
  end

  defp apply_action(state, key, {:spawn, creature_id, where, opts}, effect),
    do: spawn(state, key, creature_id, where, Map.new(opts), effect)

  defp apply_action(state, key, {:spawn, creature_id, where}, effect),
    do: spawn(state, key, creature_id, where, %{}, effect)

  defp apply_action(state, key, {:despawn, who}, effect),
    do: Enum.reduce(units(state, key, who), state, &despawn(&2, &1, effect))

  defp apply_action(state, key, {:cast, who, spell4_id, target}, effect),
    do: apply_action(state, key, {:cast, who, spell4_id, target, []}, effect)

  defp apply_action(state, key, {:cast, who, spell4_id, target, opts}, effect) do
    target_guid = one(state, key, target)

    extra =
      Map.new(
        Keyword.take(opts, [
          :spared,
          :flat,
          :repeat_ms,
          :quiet_repeats,
          :hold_facing,
          :target_visuals,
          :draw_telegraphs,
          :keep_aura_open
        ])
      )

    Enum.reduce(units(state, key, who), state, fn guid, state ->
      creature_cast(state, guid, spell4_id, target_guid, effect, extra)
    end)
  end

  defp apply_action(state, key, {:apply_aura, who, spell4_id}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if Map.has_key?(state.player_info, guid),
        do:
          effect.(
            state,
            {:player_cast, guid, %{spell4_id: spell4_id, target_id: guid, user_initiated: false}}
          ),
        else: creature_cast(state, guid, spell4_id, guid, effect)
    end)
  end

  defp apply_action(state, key, {:apply_aura, who, spell4_id, caster}, effect),
    do: apply_action(state, key, {:apply_aura, who, spell4_id, caster, []}, effect)

  defp apply_action(state, key, {:apply_aura, who, spell4_id, caster, opts}, effect) do
    case one(state, key, caster) do
      nil ->
        state

      caster_guid ->
        extra = aura_cast_extra(state, key, Map.new(opts))

        Enum.reduce(
          units(state, key, who),
          state,
          &creature_cast(&2, caster_guid, spell4_id, &1, effect, extra)
        )
    end
  end

  defp apply_action(state, key, {:move_to, who, position}, e),
    do: apply_action(state, key, {:move_to, who, position, nil}, e)

  defp apply_action(state, key, {:move_to, who, {x, _, _} = to, speed}, _e) when is_number(x) do
    now = now()

    update_creatures(
      state,
      units(state, key, who),
      &CreatureCombat.script_move(&1, to, speed, now)
    )
  end

  defp apply_action(state, key, {:patrol, who, points, opts}, _e) do
    opts = Map.new(opts)

    update_creatures(state, units(state, key, who), fn c ->
      position = CreatureCombat.current_position(c, now())

      ai =
        AI.new(position,
          wander_enabled: false,
          patrol_waypoints:
            Enum.map(points, &%{position: &1, pause_ms: Map.get(opts, :pause_ms, 0)}),
          patrol_speed: Map.get(opts, :speed, 3.0),
          patrol_mode: Map.get(opts, :mode, :cyclic)
        )

      %{c | ai: ai} |> Map.put(:move, nil) |> then(&put_in(&1.entity.position, position))
    end)
  end

  defp apply_action(state, key, {:face, who, {x, _, _} = at}, _e) when is_number(x),
    do:
      update_creatures(state, units(state, key, who), &CreatureCombat.script_face(&1, at, now()))

  defp apply_action(state, key, {:face, who, {x, _, _} = at, ms}, _e)
       when is_number(x) and is_integer(ms),
       do:
         update_creatures(
           state,
           units(state, key, who),
           &CreatureCombat.script_face(&1, at, now(), ms)
         )

  defp apply_action(state, key, {:turn, who, radians, ms}, _e)
       when is_number(radians) and is_integer(ms) and ms > 0,
       do:
         update_creatures(
           state,
           units(state, key, who),
           &CreatureCombat.script_turn(&1, radians, ms)
         )

  defp apply_action(state, key, {:pose, who, [_ | _] = samples}, _e),
    do:
      update_creatures(
        state,
        units(state, key, who),
        &CreatureCombat.script_pose(&1, samples, now())
      )

  defp apply_action(state, key, {:pose, who, [_ | _] = samples, :still}, _e),
    do:
      update_creatures(
        state,
        units(state, key, who),
        &CreatureCombat.script_pose(&1, samples, now(), still: true)
      )

  defp apply_action(state, key, {:settle, who}, _e) do
    guids = units(state, key, who)
    state = update_creatures(state, guids, &CreatureCombat.script_settle(&1, now()))
    Enum.reduce(guids, state, &aggro_spawn(&2, key, &1))
  end

  defp apply_action(state, key, {:stop, who}, _e),
    do: update_creatures(state, units(state, key, who), &CreatureCombat.script_stop(&1, now()))

  defp apply_action(state, key, {:hold, who, ms}, _e),
    do: update_creatures(state, units(state, key, who), &Map.put(&1, :casting_until, now() + ms))

  defp apply_action(state, key, {:set_faction, who, faction}, _e) do
    guids = units(state, key, who)

    for guid <- guids,
        do: to_viewers(guid, %World.ServerEntityFaction{unit_id: guid, faction: faction})

    update_creatures(state, guids, fn c ->
      spawn_def =
        (Map.get(c, :spawn_def) || %{}) |> Map.merge(%{faction1: faction, faction2: faction})

      %{c | entity: %{c.entity | faction: faction}} |> Map.put(:spawn_def, spawn_def)
    end)
  end

  defp apply_action(state, key, {:set_flags, who, flags}, _e),
    do:
      update_creatures(
        state,
        units(state, key, who),
        &Map.update(&1, :script_flags, Map.new(flags), fn f -> Map.merge(f, Map.new(flags)) end)
      )

  defp apply_action(state, key, {:set_leash, who, range}, _e),
    do: update_creatures(state, units(state, key, who), &Map.put(&1, :leash_range, range / 1))

  defp apply_action(state, key, {:set_run_speed, who, speed}, _e) when is_number(speed) and speed > 0,
    do: update_creatures(state, units(state, key, who), &Map.put(&1, :run_speed, speed / 1))

  defp apply_action(state, key, {:auto_attack, who, setting}, _e),
    do: update_creatures(state, units(state, key, who), &Map.put(&1, :auto_attack, setting))

  defp apply_action(state, key, {:set_interrupt_armor, who, value}, _e) do
    guids = units(state, key, who)

    # The client draws the armor from its maximum, property
    # InterruptArmor_Threshold (44), which it otherwise takes from its own
    # tables: -1 (impervious, a grey shield) for most scripted bosses, whatever
    # the stat says. Send the maximum first, then the count.
    for guid <- guids do
      to_viewers(guid, %World.ServerEntityPropertiesUpdate{
        unit_id: guid,
        properties: [{@property_interrupt_armor_threshold, value / 1, value / 1}]
      })

      to_viewers(guid, %World.ServerEntityStatUpdateInteger{
        unit_id: guid,
        stat: @stat_interrupt_armor,
        value: value
      })
    end

    # The spell pipeline's interrupt armor (Zone.Creatures.interrupt_armor/2,
    # F2) takes its maximum from the spawn's stat 21 and the current value
    # from :interrupt_armor; set both. :interrupt_armor_max puts the maximum
    # in the ServerEntityCreate of a player who sees the creature later.
    update_creatures(state, guids, fn c ->
      spawn_def = Map.get(c, :spawn_def) || %{}

      overrides =
        (spawn_def[:stat_overrides] || [])
        |> Enum.reject(&match?(%{stat_id: @stat_interrupt_armor}, &1))
        |> Kernel.++([%{stat_id: @stat_interrupt_armor, value: value}])

      c
      |> Map.put(:interrupt_armor, value)
      |> Map.put(
        :spawn_def,
        spawn_def |> Map.put(:stat_overrides, overrides) |> Map.put(:interrupt_armor_max, value)
      )
    end)
  end

  # Encounter tuning: a creature's maximum health, at full health. Its viewers
  # are told the new BaseHealth (property 7, ServerEntityPropertiesUpdate: the
  # client derives the bar's maximum from it) and the health.
  defp apply_action(state, key, {:set_max_health, who, value}, _e)
       when is_integer(value) and value > 0 do
    guids = units(state, key, who)

    for guid <- guids do
      to_viewers(guid, %World.ServerEntityPropertiesUpdate{
        unit_id: guid,
        properties: [{@property_base_health, value / 1, value / 1}]
      })

      to_viewers(guid, %World.ServerEntityHealthUpdate{unit_id: guid, health: value})
    end

    update_creatures(state, guids, fn c ->
      %{c | entity: %{c.entity | max_health: value, health: value}}
    end)
  end

  # Encounter tuning: scale a creature's damage (its damage-dealt multipliers,
  # properties 141-143: physical, tech, magic; Spell.DamageCalculator).
  defp apply_action(state, key, {:set_damage_scale, who, scale}, _e)
       when is_number(scale) and scale > 0 do
    update_creatures(state, units(state, key, who), fn c ->
      base =
        BezgelorWorld.CreatureProperties.properties(
          c.entity.creature_id || 0,
          c.entity.level || 1
        )

      scaled = Map.new(@damage_dealt_properties, fn p -> {p, (base[p] || 1.0) * scale} end)

      %{
        c
        | entity:
            Map.put(
              c.entity,
              :properties,
              Map.merge(Map.get(c.entity, :properties) || %{}, scaled)
            )
      }
    end)
  end

  defp apply_action(state, key, {:fixate, who, target, ms}, _e) do
    case one(state, key, target) do
      nil ->
        state

      target_guid ->
        update_creatures(
          state,
          units(state, key, who),
          &Map.put(&1, :fixate, {target_guid, now() + ms})
        )
    end
  end

  defp apply_action(state, key, {:threat_reset, who}, _e),
    do:
      update_creatures(state, units(state, key, who), fn c ->
        put_in(c.ai.threat_table, Map.new(c.ai.threat_table, fn {g, _} -> {g, 0} end))
      end)

  defp apply_action(state, key, {:evade, who}, _e),
    do:
      update_creatures(state, units(state, key, who), fn c -> put_in(c.ai.threat_table, %{}) end)

  defp apply_action(state, key, {:set_health, who, value}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      case creature(state, guid) do
        %{entity: %{max_health: max, health: health}}
        when is_integer(max) and is_integer(health) ->
          new =
            case value do
              {:pct, p} -> round(max * p / 100)
              n when is_integer(n) -> n
            end
            |> max(0)
            |> min(max)

          cond do
            new == 0 ->
              effect.(state, {:damage, guid, health, nil})

            true ->
              to_viewers(guid, %World.ServerEntityHealthUpdate{unit_id: guid, health: new})
              update_creatures(state, [guid], &put_in(&1.entity.health, new))
          end

        _ ->
          state
      end
    end)
  end

  defp apply_action(state, key, {:hurt, who, amount, source}, effect) when is_integer(amount) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      effect.(state, {:damage, guid, amount, if(source, do: one(state, key, source))})
    end)
  end

  defp apply_action(state, key, {:kill, who}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      case creature(state, guid) do
        %{entity: %{health: h}} when is_integer(h) and h > 0 ->
          effect.(state, {:damage, guid, h, nil})

        _ ->
          state
      end
    end)
  end

  defp apply_action(state, key, {:stand_state, who, stand_state, emote_id}, _e) do
    for guid <- units(state, key, who),
        do:
          to_viewers(guid, %World.ServerEntityStandState{
            unit_id: guid,
            stand_state: stand_state,
            emote_id: emote_id
          })

    state
  end

  defp apply_action(state, key, {:stand_state, who, stand_state}, _e) do
    for guid <- units(state, key, who),
        do:
          to_viewers(guid, %World.ServerEntityStandState{unit_id: guid, stand_state: stand_state})

    state
  end

  defp apply_action(state, key, {:door, who, open_or_close}, _e) do
    open? = open_or_close == :open
    guids = units(state, key, who)

    for guid <- guids,
        do:
          to_viewers(guid, %World.ServerEntityStandState{
            unit_id: guid,
            stand_state: if(open?, do: @door_open, else: @door_closed)
          })

    update_creatures(state, guids, &Map.put(&1, :door_open, open?))
  end

  defp apply_action(state, key, {:advance_objective, player, objective_id, amount}, effect),
    do:
      Enum.reduce(
        units(state, key, player),
        state,
        &effect.(&2, {:quest_advance, &1, objective_id, amount})
      )

  defp apply_action(state, key, {:use_unit, player, unit}, effect) do
    case one(state, key, unit) do
      nil ->
        state

      unit_id ->
        Enum.reduce(units(state, key, player), state, &effect.(&2, {:use_unit, &1, unit_id}))
    end
  end

  defp apply_action(state, key, {:hide_from, player, who}, effect),
    do: per_viewer(state, key, player, who, :hide_unit, effect)

  defp apply_action(state, key, {:show_to, player, who}, effect),
    do: per_viewer(state, key, player, who, :show_unit, effect)

  defp apply_action(state, key, {:quest_push, player, quest_id}, effect),
    do:
      Enum.reduce(
        units(state, key, player),
        state,
        &effect.(
          &2,
          {:player_quests, &1,
           fn info -> BezgelorWorld.Zone.PlayerQuests.push(info, quest_id) end}
        )
      )

  defp apply_action(state, key, {:quest_finish, player, quest_id}, effect),
    do:
      Enum.reduce(
        units(state, key, player),
        state,
        &effect.(
          &2,
          {:player_quests, &1,
           fn info -> BezgelorWorld.Zone.PlayerQuests.finish(info, quest_id) end}
        )
      )

  defp apply_action(state, key, {:tutorial, player, tutorial_id}, _effect) do
    for guid <- units(state, key, player),
        %{character: %{id: cid}} when is_integer(cid) <- [state.player_info[guid]] do
      # The progress tracker records it and sends ServerTutorial; it is called,
      # so not from the zone process.
      Task.start(fn -> BezgelorWorld.Tutorials.send_tutorial(cid, tutorial_id) end)
    end

    state
  end

  defp apply_action(state, key, {:quest_objective, player, type, data, amount}, effect),
    do:
      Enum.reduce(
        units(state, key, player),
        state,
        &effect.(&2, {:quest_objective, &1, type, data, amount})
      )

  # Out of the instance to where the player came in from (an exit console): `{:leave_instance, player}`.
  defp apply_action(state, key, {:leave_instance, player}, _e) do
    for guid <- units(state, key, player), %{connection: c} <- [state.player_info[guid]] do
      # (the connection answers the sender; nobody waits for it)
      send(
        c,
        {:run, spawn(fn -> :ok end), make_ref(),
         &BezgelorWorld.Instances.exit_instance(&1, :exit_console)}
      )
    end

    state
  end

  defp apply_action(state, key, {:teleport, player, location}, _e) do
    location =
      case location do
        {:world_location, id} ->
          case BezgelorProtocol.Teleport.world_location(id) do
            {:ok, loc} -> loc
            :error -> raise ArgumentError, "unknown WorldLocation2 #{id}"
          end

        %{} = loc ->
          loc
      end

    for guid <- units(state, key, player), %{connection: c} <- [state.player_info[guid]] do
      Logger.info("[Script] Teleporting player #{guid} to world #{location.world_id}",
        zone_id: state.zone_id
      )

      send(c, {:teleport_to, Map.put(location, :source, :script)})
    end

    state
  end

  defp apply_action(state, key, {:cinematic, player, module}, _e),
    do: Enum.reduce(units(state, key, player), state, &play_cinematic(&2, &1, module))

  defp apply_action(state, key, {:public_event, op, event_id}, effect),
    do: public_event(state, key, op, event_id, nil, effect)

  defp apply_action(state, key, {:public_event, op, event_id, arg}, effect),
    do: public_event(state, key, op, event_id, arg, effect)

  defp apply_action(
         state,
         key,
         {:public_event, :advance, event_id, objective_id, amount},
         effect
       ),
       do: public_event(state, key, :advance, event_id, {objective_id, amount}, effect)

  defp apply_action(state, key, {:set_phase, phase}, effect),
    do: fire(state, key, :on_signal, [:phase, phase], effect)

  defp apply_action(state, _key, {:world_phase, _who, _phase} = action, _e) do
    Logger.warning("[Script] World phasing isn't supported yet: #{Actions.describe(action)}",
      zone_id: state.zone_id
    )

    state
  end

  defp apply_action(state, key, {:timer, name, ms}, _e),
    do: put(state, Scripts.start_timer(scripts(state), key, name, ms, nil))

  defp apply_action(state, key, {:timer, name, ms, data}, _e),
    do: put(state, Scripts.start_timer(scripts(state), key, name, ms, data))

  defp apply_action(state, key, {:cancel_timer, name}, _e),
    do: put(state, Scripts.cancel_timer(scripts(state), key, name))

  defp apply_action(state, key, {:cancel_timers}, _e),
    do: put(state, Scripts.cancel_timers(scripts(state), key))

  defp apply_action(state, key, {:signal, to, name, data}, effect) do
    s = scripts(state)

    targets =
      case to do
        :map ->
          Scripts.keys(s, :map)

        :self ->
          [key]

        {:creature, guid} ->
          Scripts.creature_keys(s, guid)

        {:creature_id, id} ->
          Enum.flat_map(units(state, key, {:creature_id, id}), &Scripts.creature_keys(s, &1))

        {:public_event, id} ->
          for {:public_event, ^id, _} = k <- Map.keys(s.instances), do: k
      end

    Enum.reduce(targets, state, &fire(&2, &1, :on_signal, [name, data], effect))
  end

  # A communicator talking head (BezgelorWorld.TalkingHeads): a CommunicatorMessages row or a
  # text line with a portrait, to players; a bank's line is picked once for everybody.
  defp apply_action(state, key, {:talking_head, who, spec}, _e) do
    lines = BezgelorWorld.TalkingHeads.resolve(spec)

    for guid <- units(state, key, who),
        %{character: character} <- [state.player_info[guid]],
        packet <-
          BezgelorWorld.TalkingHeads.packets(
            lines,
            BezgelorWorld.Spell.Unit.player_facts(character)
          ) do
      send_packet(state, guid, packet)
    end

    if lines != [] do
      Logger.debug("[TalkingHeads] #{inspect(lines, limit: 4)} in world #{state.zone_id}",
        zone_id: state.zone_id
      )

      :telemetry.execute([:bezgelor, :talking_head, :played], %{count: length(lines)}, %{
        world_id: state.zone_id
      })
    end

    state
  end

  defp apply_action(state, key, {:packet, who, %_{} = packet}, _e) do
    for guid <- units(state, key, who), do: send_packet(state, guid, packet)
    state
  end

  # A client LuaEvent (LuaEvent.tbl) to players: `{:lua_event, who, event_id, args}`.
  defp apply_action(state, key, {:lua_event, who, event_id, args}, _e) do
    packet = %World.ServerQuestLuaEvent{event_id: event_id, args: args}
    for guid <- units(state, key, who), do: send_packet(state, guid, packet)
    state
  end

  # A spell's visuals alone on players, each casting it on itself with no effect row run: `{:visual, who, spell4_id}`.
  defp apply_action(state, key, {:visual, who, spell4_id}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if Map.has_key?(state.player_info, guid),
        do:
          effect.(
            state,
            {:player_cast, guid,
             %{spell4_id: spell4_id, target_id: guid, user_initiated: false, visual_only: true}}
          ),
        else: state
    end)
  end

  # A VisualEffect row played on units or players with no spell: `{:visual_effect, who, visual_effect_id}`. It is a
  # keyframe of a cinematic (ServerCinematicVisualEffectAdd), and the client plays keyframes only inside one, so each is
  # sent as a cinematic of its own with nothing else in it (no camera, no bars), to everybody in the zone.
  @visual_effect_ms 4_000
  defp apply_action(state, key, {:visual_effect, who, visual_effect_id}, _effect) do
    for guid <- units(state, key, who) do
      packets = [
        {:server_cinematic_notify, %World.ServerCinematicNotify{delay: @visual_effect_ms}},
        {:server_cinematic_visual_effect_add,
         %World.ServerCinematicVisualEffectAdd{
           visual_effect_unique_id: visual_effect_key(guid, visual_effect_id),
           visual_effect_id: visual_effect_id,
           unit_id: guid
         }},
        {:server_cinematic_notify, %World.ServerCinematicNotify{delay: @visual_effect_ms}},
        {:server_cinematic_complete, %World.ServerCinematicComplete{}}
      ]

      for {_pg, %{connection: conn}} <- state.player_info,
          {opcode, packet} <- packets,
          do: Connection.send_packet(conn, opcode, encode(packet))
    end

    state
  end

  # A player's screen fades to black, over the UI too, and stays black: `{:fade, who}`, until `{:fade_end, who}`.
  # The client does it for ServerCinematicWhiteOut (it needs no cinematic, takes no control and hides nothing) and
  # comes back for ServerCinematicEnd. Seen in the client; the length of the fade is the client's.
  defp apply_action(state, key, {fade, who}, _effect) when fade in [:fade, :fade_end] do
    {opcode, packet} =
      if fade == :fade,
        do: {:server_cinematic_white_out, %World.ServerCinematicWhiteOut{}},
        else: {:server_cinematic_end, %World.ServerCinematicEnd{}}

    for guid <- units(state, key, who),
        %{connection: conn} <- [state.player_info[guid]],
        do: Connection.send_packet(conn, opcode, encode(packet))

    state
  end

  # A visual effect of `{:visual_effect, ...}` ended (one that lasts until it is: a sky, an attached model):
  # `{:visual_effect_end, who, visual_effect_id}`.
  defp apply_action(state, key, {:visual_effect_end, who, visual_effect_id}, _effect) do
    for guid <- units(state, key, who) do
      packets = [
        {:server_cinematic_notify, %World.ServerCinematicNotify{delay: 100}},
        {:server_cinematic_visual_effect_end,
         %World.ServerCinematicVisualEffectEnd{
           visual_effect_unique_id: visual_effect_key(guid, visual_effect_id)
         }},
        {:server_cinematic_notify, %World.ServerCinematicNotify{delay: 100}},
        {:server_cinematic_complete, %World.ServerCinematicComplete{}}
      ]

      for {_pg, %{connection: conn}} <- state.player_info,
          {opcode, packet} <- packets,
          do: Connection.send_packet(conn, opcode, encode(packet))
    end

    state
  end

  # A FullScreenEffect row over a player's screen (the UI stays): `{:screen_effect, who, full_screen_effect_id}`, until
  # `{:screen_effect_end, who, id}`. The client draws one for a spell's FullScreenEffect effect (95) while its aura
  # lasts, so the player is given a spell that has that effect and nothing else: Spell4 56620 (row 2, the black
  # shutter of Blind, 15 s), 79607 (row 19, the black vignette, 19 s), 44548 (row 7, the white shutter, 5 s).
  @screen_effect_spells %{2 => 56_620, 19 => 79_607, 7 => 44_548}
  defp apply_action(state, key, {:screen_effect, who, id}, effect) do
    case @screen_effect_spells[id] do
      nil ->
        Logger.warning("[Script] No spell carries FullScreenEffect #{id}", zone_id: state.zone_id)
        state

      spell ->
        Enum.reduce(units(state, key, who), state, fn guid, state ->
          if Map.has_key?(state.player_info, guid),
            do:
              effect.(
                state,
                {:player_cast, guid, %{spell4_id: spell, target_id: guid, user_initiated: false}}
              ),
            else: state
        end)
    end
  end

  defp apply_action(state, key, {:screen_effect_end, who, id}, effect) do
    case @screen_effect_spells[id] do
      nil -> state
      spell -> apply_action(state, key, {:remove_aura, who, spell}, effect)
    end
  end

  # Take an aura off players: `{:remove_aura, who, spell4_id}`; off a creature only when its own
  # script names itself (`:self`: a Channeler's barrier a strike broke, Blade-Wind's Static
  # Field). Other creatures a script names keep their auras, as before.
  defp apply_action(state, key, {:remove_aura, who, spell4_id}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if who == :self or Map.has_key?(state.player_info, guid),
        do: effect.(state, {:remove_aura, guid, spell4_id}),
        else: state
    end)
  end

  defp apply_action(state, key, {:award, who, achievement_id, bit}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if Map.has_key?(state.player_info, guid),
        do: effect.(state, {:award, guid, achievement_id, bit}),
        else: state
    end)
  end

  defp apply_action(state, key, {:award, who, achievement_id}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if Map.has_key?(state.player_info, guid),
        do: effect.(state, {:award, guid, achievement_id}),
        else: state
    end)
  end

  # A battleground stat of a player: `{:pvp, :stat, player, stat, amount}`.
  defp apply_action(state, key, {:pvp, :stat, who, stat, amount}, _e) do
    Enum.reduce(
      units(state, key, who),
      state,
      &BezgelorWorld.Zone.PvpHooks.add_stat(&2, &1, stat, amount)
    )
  end

  # An objective event of the whole match (no player): `{:pvp, :objective, :match, kind, team, score}`.
  defp apply_action(state, _key, {:pvp, :objective, :match, kind, team, score}, _e) do
    pvp = BezgelorWorld.Zone.PvpHooks.get(state)

    Logger.info(
      "[Pvp] match #{pvp && pvp.match_id}: #{kind} (team #{inspect(team)}, #{inspect(score)})",
      zone_id: state.zone_id
    )

    :telemetry.execute([:bezgelor, :pvp, :objective], %{count: 1}, %{
      match_id: pvp && pvp.match_id,
      objective: kind,
      team: team,
      score: score
    })

    Bezgelor.Events.emit(:pvp_objective, %{
      character_id: nil,
      match_id: pvp && pvp.match_id,
      objective: kind,
      team: team,
      score: score,
      world_id: state.zone_id,
      instance_id: state.instance_id
    })

    state
  end

  # An objective event for the stream: `{:pvp, :objective, player, kind, team, score}`.
  defp apply_action(state, key, {:pvp, :objective, who, kind, team, score}, _e) do
    pvp = BezgelorWorld.Zone.PvpHooks.get(state)

    for guid <- units(state, key, who) do
      cid = get_in(state, [:player_info, guid, :character, Access.key(:id)])

      :telemetry.execute([:bezgelor, :pvp, :objective], %{count: 1}, %{
        match_id: pvp && pvp.match_id,
        objective: kind,
        team: team,
        score: score
      })

      Bezgelor.Events.emit(:pvp_objective, %{
        character_id: cid,
        match_id: pvp && pvp.match_id,
        objective: kind,
        team: team,
        score: score,
        world_id: state.zone_id,
        instance_id: state.instance_id
      })
    end

    state
  end

  # Between rounds of a battleground (Halls of the Bloodsworn): a truce (nobody can
  # be hurt), a team's start moved, everybody sent to their start.
  defp apply_action(state, _key, {:pvp, :truce, on?}, _e),
    do: BezgelorWorld.Zone.PvpHooks.set_truce(state, on?)

  defp apply_action(state, _key, {:pvp, :start, team, start}, _e),
    do: BezgelorWorld.Zone.PvpHooks.set_start(state, team, start)

  defp apply_action(state, _key, {:pvp, :regroup}, effect),
    do: BezgelorWorld.Zone.PvpHooks.regroup(state, effect)

  # Move players to a position without a world change (an ejector panel throws
  # enemies off their point, a launcher carries a group to the next room):
  # `{:push, who, {x, y, z}}`, with `loading_screen: true` for a far one.
  defp apply_action(state, key, {:push, who, position}, effect),
    do: apply_action(state, key, {:push, who, position, []}, effect)

  defp apply_action(state, key, {:push, who, position, opts}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if Map.has_key?(state.player_info, guid),
        do: effect.(state, {:carry, guid, position, opts}),
        else: state
    end)
  end

  # A path mission step for a player (BezgelorWorld.Zone.PlayerPaths.advance/3).
  defp apply_action(state, _key, {:path_mission, player, mission_id, step}, effect),
    do: effect.(state, {:path_mission, player, mission_id, step})

  # A battleground's winner (the map script): BezgelorWorld.Matching.Manager.
  defp apply_action(state, _key, {:match, :finish, {:pvp, winner, reason}}, _e) do
    BezgelorWorld.Matching.Manager.pvp_finished(
      {state.zone_id, state.instance_id},
      winner,
      reason
    )

    state
  end

  # The zone's instance is a group finder match and it is over (an expedition
  # script reporting its public event's end): BezgelorWorld.Matching.Manager.
  defp apply_action(state, _key, {:match, :finish, result}, _e) do
    BezgelorWorld.Matching.Manager.match_finished({state.zone_id, state.instance_id}, result)
    state
  end

  # The script is done: it unloads (its timers go with it).
  defp apply_action(state, key, {:finish}, effect), do: unload(state, key, effect)

  defp apply_action(state, key, {:log, level, message}, _e) do
    name = with %{name: name} <- Scripts.get(scripts(state), key), do: name
    Logger.log(level, "[Script] #{name}: #{message}", zone_id: state.zone_id)
    state
  end

  defp apply_action(_state, _key, action, _e) do
    raise ArgumentError, "unknown script action #{Actions.describe(action)}"
  end

  # -- action helpers ----------------------------------------------------------------------

  # A line the client looks up itself (ServerStoryTextUnit): its voice-over and its visual are the client's.
  defp talk(state, key, who, {:line, text_id}, _channel, range) when is_integer(text_id) do
    for guid <- units(state, key, who), %{} = c <- [creature(state, guid)] do
      position = CreatureCombat.current_position(c, now())

      data =
        encode(%World.ServerStoryTextUnit{
          text_id: text_id,
          unit_id: guid,
          text_bubble_range: range
        })

      for {pg, %{connection: conn}} <- state.player_info,
          %Entity{position: pp} <- [state.entities[pg]],
          Context.distance(pp, position) <= range,
          do: Connection.send_packet(conn, :server_story_text_unit, data)
    end

    state
  end

  defp talk(state, key, who, text, channel, range) do
    text = text(text)

    for guid <- units(state, key, who), %{entity: e} = c <- [creature(state, guid)] do
      position = CreatureCombat.current_position(c, now())

      line = %ServerChat{
        channel_type: channel,
        from_name: e.name || "",
        text: text,
        unit_id: guid
      }

      data = encode(line)

      for {pg, %{connection: conn}} <- state.player_info,
          %Entity{position: pp} <- [state.entities[pg]],
          Context.distance(pp, position) <= range,
          do: Connection.send_packet(conn, :server_chat, data)
    end

    state
  end

  defp text({:text_id, id}) do
    case BezgelorData.get_text(id) do
      {:ok, text} -> text
      _ -> ""
    end
  end

  defp text(text) when is_binary(text), do: text
  # A list of lines (a boss's pool of cries): one at random.
  defp text([_ | _] = lines), do: lines |> Enum.random() |> text()

  defp spawn(state, key, creature_id, where, opts, effect) do
    count = Map.get(opts, :count, 1)
    positions = spawn_positions(state, key, where, count)

    Enum.reduce(positions, state, fn position, state ->
      {x, y, z} = position

      spawn_def =
        %{
          creature_id: creature_id,
          position: [x, y, z],
          rotation: {Map.get(opts, :yaw, 0.0) / 1, 0.0, 0.0}
        }
        |> then(
          &if(f = opts[:faction] || table_faction(creature_id, opts),
            do: Map.merge(&1, %{faction1: f, faction2: f}),
            else: &1
          )
        )
        |> then(
          &if(opts[:door],
            do: Map.put(&1, :entity_type, World.ServerEntityCreate.door_type()),
            else: &1
          )
        )
        # A creature spawned as it stood in a capture (an expedition's rooms):
        # its entity type, display and outfit.
        # `active_prop_id`: the prop of the client's own map the unit stands for (a door's gate,
        # ServerEntityCreate's WorldPlacement type 1); the client draws and animates that prop as the unit.
        |> then(
          &Map.merge(
            &1,
            Map.take(opts, [:entity_type, :display_info, :outfit_info, :birth, :active_prop_id])
          )
        )
        # `only_for`: the player the unit is for, shown to no one else (`CreatureView.shown_to?/2`).
        |> then(&if(opts[:only_for], do: Map.put(&1, :only_for, opts[:only_for]), else: &1))
        |> then(
          &if(
            l =
              opts[:level] || owner_level(state, key) ||
                captured_level(state, creature_id, position),
            do: Map.put(&1, :stat_overrides, [%{stat_id: 10, value: l}]),
            else: &1
          )
        )

      case Creatures.spawn_dynamic(state.zone_creatures, spawn_def) do
        {{:ok, guid}, cs} ->
          state = %{state | zone_creatures: cs}

          state =
            put(state, Scripts.update(scripts(state), key, &tag_spawn(&1, opts[:tag], guid)))

          Logger.debug("[Script] Spawned #{creature_id} (#{guid}) at #{inspect(position)}")
          state = effect.(state, {:introduce_creature, guid})
          state = attach_creature(state, guid, creature_id, effect)

          state =
            case player_view_of_creature(state, guid) do
              nil -> state
              view -> fire_type(state, :map, :on_add_to_map, [view], effect)
            end

          if opts[:aggro], do: aggro_spawn(state, key, guid), else: state

        {{:error, reason}, _cs} ->
          Logger.warning("[Script] Spawn of #{creature_id} failed: #{inspect(reason)}",
            zone_id: state.zone_id
          )

          state
      end
    end)
  end

  # A creature spawned without a faction takes its Creature2 factionId (a
  # boss's adds are hostile Pell, 586); doors and portals keep the default.
  defp table_faction(creature_id, opts) do
    if opts[:door] || opts[:entity_type] not in [nil, 0],
      do: nil,
      else: BezgelorWorld.CreatureProperties.faction(creature_id)
  end

  defp tag_spawn(instance, nil, _guid), do: instance

  defp tag_spawn(instance, tag, guid),
    do: %{instance | spawned: Map.update(instance.spawned, tag, [guid], &(&1 ++ [guid]))}

  # Forget spawned unit ids that are gone (despawned, or a script spawn's corpse removed).
  defp prune_spawned(state) do
    creatures = state.zone_creatures.creatures

    put(
      state,
      Enum.reduce(Map.keys(scripts(state).instances), scripts(state), fn key, s ->
        Scripts.update(s, key, fn i ->
          %{
            i
            | spawned:
                Map.new(i.spawned, fn {tag, guids} ->
                  {tag, Enum.filter(guids, &Map.has_key?(creatures, &1))}
                end)
          }
        end)
      end)
    )
  end

  defp spawn_positions(_state, _key, {x, y, z} = position, count)
       when is_number(x) and is_number(y) and is_number(z),
       do: List.duplicate(position, count)

  # A list of positions: one creature on each (a boss's cages, an event's sphere lanes).
  defp spawn_positions(_state, _key, [{x, y, z} | _] = positions, _count)
       when is_number(x) and is_number(y) and is_number(z),
       do: positions

  defp spawn_positions(state, key, :self, count),
    do: spawn_positions(state, key, {:around, :self, 0.0}, count)

  # A unit that cannot be found (no guid, or a guid with no position: an owner that left the map while its script
  # still runs) spawns nothing.
  defp spawn_positions(state, key, {:around, who, radius}, count) do
    with guid when guid != nil <- one(state, key, who),
         {cx, cy, cz} <- unit_position(state, guid) do
      for i <- 0..(count - 1) do
        angle = 2 * :math.pi() * i / max(count, 1)
        {cx + radius * :math.cos(angle), cy, cz + radius * :math.sin(angle)}
      end
    else
      _ -> []
    end
  end

  defp aggro_spawn(state, key, guid) do
    target =
      with owner when is_integer(owner) <- owner_of(state, key),
           %{ai: %{target_guid: t}} when is_integer(t) <- state.zone_creatures.creatures[owner] do
        t
      else
        _ ->
          position = unit_position(state, guid)

          state.player_info
          |> Map.keys()
          |> Enum.filter(
            &match?(%Entity{health: h} when is_integer(h) and h > 0, state.entities[&1])
          )
          |> Enum.reject(&BezgelorWorld.Zone.Arrival.arriving?(state.player_info[&1]))
          |> Enum.min_by(&Context.distance(state.entities[&1].position, position), fn -> nil end)
      end

    if target,
      do: %{
        state
        | zone_creatures: Creatures.enter_combat(state.zone_creatures, guid, target, now())
      },
      else: state
  end

  defp despawn(state, guid, effect) do
    if Map.has_key?(state.zone_creatures.creatures, guid) do
      view = player_view_of_creature(state, guid)

      state =
        Enum.reduce(Scripts.creature_keys(scripts(state), guid), state, &unload(&2, &1, effect))

      state =
        if view, do: fire_type(state, :map, :on_remove_from_map, [view], effect), else: state

      Logger.debug("[Script] Despawned #{guid}")

      prune_spawned(%{
        state
        | zone_creatures: Creatures.remove(state.zone_creatures, guid),
          creature_casters: Map.delete(state.creature_casters, guid)
      })
    else
      state
    end
  end

  # A creature casts: it faces the target (the telegraphs are placed facing
  # it) and stands for the cast time and channel.
  # What `{:apply_aura, who, spell, caster, opts}` adds to the cast: the spell it is a proxy of
  # (`parent:`), the unit it comes from (`origin:`, `%{guid, position}`) and where a Subdue drops the
  # weapon (`subdue_at:`).
  defp aura_cast_extra(state, key, opts) do
    parent =
      case opts[:parent] do
        id when is_integer(id) and id > 0 -> %{parent_spell4_id: id, root_spell4_id: id}
        _ -> %{}
      end

    origin =
      with ref when ref != nil <- opts[:origin],
           guid when is_integer(guid) <- one(state, key, ref),
           {_, _, _} = position <- unit_position(state, guid) do
        %{origin_unit: %{guid: guid, position: position}}
      else
        _ -> %{}
      end

    # (`subdue_at:` where a Subdue the cast lands drops the weapon, Zone.SubdueHooks)
    at =
      case opts[:subdue_at] do
        {_, _, _} = at -> %{subdue_at: at}
        _ -> %{}
      end

    parent |> Map.merge(origin) |> Map.merge(at)
  end

  defp creature_cast(state, guid, spell4_id, target_guid, effect, extra \\ %{}) do
    case creature(state, guid) do
      %{ai: %{state: ai_state}} = c when ai_state != :dead ->
        now = now()
        position = CreatureCombat.current_position(c, now)

        yaw =
          case target_guid && target_guid != guid && unit_position(state, target_guid) do
            {_, _, _} = tp -> BezgelorCore.Telegraph.angle_to(position, tp)
            _ -> elem(c.entity.rotation || {0.0, 0.0, 0.0}, 0)
          end

        # A cast on itself turns nothing: the unit keeps the pitch a script gave it (`{:face, ...}`).
        {pitch, roll} =
          case {target_guid && target_guid != guid, c.entity.rotation} do
            {false, {_, p, r}} -> {p, r}
            {nil, {_, p, r}} -> {p, r}
            _ -> {0.0, 0.0}
          end

        busy = spell_busy_ms(spell4_id)

        state =
          update_creatures(state, [guid], fn c ->
            c
            |> put_in([:entity, Access.key(:rotation)], {yaw / 1, pitch, roll})
            |> Map.put(:casting_until, now + busy)
          end)

        # The target's position: telegraphs that land on the target are placed there.
        target_position =
          if target_guid && target_guid != guid, do: unit_position(state, target_guid)

        request =
          %{spell4_id: spell4_id, target_id: target_guid || 0, user_initiated: false}
          |> Map.merge(extra)
          |> then(
            &if(target_position, do: Map.put(&1, :target_position, target_position), else: &1)
          )

        effect.(state, {:creature_cast, guid, request})

      _ ->
        state
    end
  end

  # How long a creature stands for a spell: its cast bar (a channel's max time, else the cast
  # time; the channel columns of a spell that does not channel are not read, #293), but not
  # the phases of a Multiphase spell without a cast time (`CastMethod.stand_ms/1`).
  defp spell_busy_ms(spell4_id) do
    case BezgelorData.Store.get(:spells, spell4_id) do
      {:ok, spell} -> BezgelorWorld.Spell.CastMethod.stand_ms(spell)
      _ -> 0
    end
  end

  # A script's public event action: the event itself is BezgelorWorld.Zone.PublicEvents
  # (packets, members, objectives); its transitions come back through
  # public_event_transitions/4 as script hooks.
  defp public_event(state, key, op, event_id, arg, effect) do
    Logger.debug("[Script] #{inspect(key)} public event #{event_id} #{op} #{inspect(arg)}")

    :telemetry.execute([:bezgelor, :script, :public_event], %{count: 1}, %{
      event_id: event_id,
      op: op,
      zone_id: state.zone_id
    })

    BezgelorWorld.Zone.PublicEvents.script_op(state, op, event_id, arg, effect)
  end

  @doc """
  A public event changed (`BezgelorWorld.Zone.PublicEvents`): the event's
  scripts load when it starts and hear `on_public_event_status`,
  `on_objective_status`, `on_public_event_phase` and `on_vote_finished`; map
  scripts hear `on_public_event_objective(event_id, objective_id, status, count)`
  and `on_public_event_vote(event_id, vote_id, winner)`; when it finishes, map
  scripts hear `on_public_event_finish(event_id, result)` and the event's
  scripts unload.
  """
  def public_event_transitions(state, _event_id, [], _effect), do: state

  def public_event_transitions(state, event_id, transitions, effect) do
    Enum.reduce(transitions, state, fn t, state ->
      case t do
        {:started} ->
          state =
            Enum.reduce(
              Scripts.bindings(scripts(state), :public_event, event_id),
              state,
              fn {module, args}, state ->
                load(
                  state,
                  {:public_event, event_id, module},
                  :public_event,
                  module,
                  args,
                  event_id,
                  effect
                )
              end
            )

          fire_event_scripts(state, event_id, :on_public_event_status, [:active], effect)

        {:objective, objective_id, status, count} ->
          state =
            fire_type(
              state,
              :map,
              :on_public_event_objective,
              [event_id, objective_id, status, count],
              effect
            )

          fire_event_scripts(state, event_id, :on_objective_status, [objective_id, count], effect)

        {:phase, phase} ->
          fire_event_scripts(state, event_id, :on_public_event_phase, [phase], effect)

        {:vote, vote_id, winner} ->
          state =
            fire_type(state, :map, :on_public_event_vote, [event_id, vote_id, winner], effect)

          fire_event_scripts(state, event_id, :on_vote_finished, [vote_id, winner], effect)

        {:finished, result} ->
          state = fire_event_scripts(state, event_id, :on_public_event_status, [result], effect)
          state = fire_type(state, :map, :on_public_event_finish, [event_id, result], effect)

          Enum.reduce(event_script_keys(state, event_id), state, &unload(&2, &1, effect))

        _ ->
          state
      end
    end)
  end

  defp event_script_keys(state, event_id),
    do: for({:public_event, ^event_id, _} = k <- Map.keys(scripts(state).instances), do: k)

  defp fire_event_scripts(state, event_id, hook, args, effect),
    do: Enum.reduce(event_script_keys(state, event_id), state, &fire(&2, &1, hook, args, effect))

  @doc "Spawn a creature for another zone system (public events): `{state, guid | nil}`."
  def spawn_unit(state, creature_id, position, opts, effect) do
    before = state.zone_creatures.creatures

    state =
      spawn(
        state,
        {:system, :public_event},
        creature_id,
        position,
        Map.put(opts, :count, 1),
        effect
      )

    guid =
      state.zone_creatures.creatures
      |> Map.keys()
      |> Enum.find(&(not Map.has_key?(before, &1)))

    {state, guid}
  end

  @doc "Remove a creature another zone system spawned."
  def despawn_unit(state, guid, effect), do: despawn(state, guid, effect)

  # -- cinematics --------------------------------------------------------------------------

  defp play_cinematic(state, guid, module) do
    s = scripts(state)
    queue = Map.get(s.cinematics, guid, %{current: nil, queue: []})
    now = now()

    busy? =
      case queue.current do
        {_m, started, duration} -> now < started + duration + @cinematic_grace_ms
        nil -> false
      end

    if busy? do
      put(state, %{
        s
        | cinematics: Map.put(s.cinematics, guid, %{queue | queue: queue.queue ++ [module]})
      })
    else
      case {state.player_info[guid], state.entities[guid]} do
        {%{connection: conn} = info, %Entity{} = e} ->
          viewer = viewer(state, guid, e, info)
          cinematic = module.build(viewer)

          for packet <- Cinematic.packets(cinematic, viewer),
              do: Connection.send_packet(conn, packet.__struct__.opcode(), encode(packet))

          Logger.info("[Script] Playing cinematic #{module.name()} for player #{guid}",
            zone_id: state.zone_id
          )

          :telemetry.execute([:bezgelor, :script, :cinematic], %{count: 1}, %{
            cinematic: module.name(),
            zone_id: state.zone_id
          })

          put(state, %{
            s
            | cinematics:
                Map.put(s.cinematics, guid, %{queue | current: {module, now, cinematic.duration}})
          })

        _ ->
          state
      end
    end
  end

  defp viewer(state, guid, %Entity{} = e, info) do
    character = Map.get(info, :character, %{})

    %{
      guid: guid,
      position: e.position,
      faction: Map.get(character, :faction_id),
      race: Map.get(character, :race),
      visible_creature: fn creature_id ->
        state.zone_creatures
        |> Creatures.in_range(e.position, @visible_range, true, now())
        |> Enum.filter(&(&1.entity.creature_id == creature_id))
        |> Enum.min_by(&Context.distance(&1.entity.position, e.position), fn -> nil end)
        |> case do
          nil -> nil
          c -> c.entity.guid
        end
      end
    }
  end

  # -- references ------------------------------------------------------------------------

  defp owner_of(state, key),
    do: with(%{owner: owner} <- Scripts.get(scripts(state), key), do: owner)

  # A creature script's adds fight at its level unless the spawn says otherwise (a scripted
  # spawn has no captured Level stat; the template's placeholder is a random level for
  # tiers above 4: a boss's Gusts and Twisters were level 1-50). Map scripts name theirs.
  # The level the zone's captured spawns of this creature stand at (their Level stat), the
  # nearest one's when they differ. A unit an event or a script spawns again (the Megatech
  # Warbot of The Last Resistance, Creature2 31792, whose row allows levels 1 to 50) stood at
  # a random level in its row's range without it: a level 6 Warbot came back at level 24 or 44.
  defp captured_level(state, creature_id, {x, y, z}) do
    state.zone_creatures.creatures
    |> Map.values()
    |> Enum.flat_map(fn
      %{entity: %{creature_id: ^creature_id}, spawn_def: spawn_def, spawn_position: {sx, sy, sz}} ->
        case captured_level_stat(spawn_def) do
          nil -> []
          level -> [{(sx - x) ** 2 + (sy - y) ** 2 + (sz - z) ** 2, level}]
        end

      _ ->
        []
    end)
    |> Enum.min_by(&elem(&1, 0), fn -> {nil, nil} end)
    |> elem(1)
  end

  # A captured spawn's Level stat; a unit spawned at run time (respawn time 0) is not one.
  defp captured_level_stat(%{respawn_time_ms: ms} = spawn_def) when is_integer(ms) and ms > 0 do
    Enum.find_value(spawn_def[:stat_overrides] || [], fn
      %{stat_id: 10, value: level} when level > 0 -> trunc(level)
      _ -> nil
    end)
  end

  defp captured_level_stat(_spawn_def), do: nil

  defp owner_level(state, key) do
    with guid when is_integer(guid) <- owner_of(state, key),
         %{entity: %{level: level}} when is_integer(level) and level > 0 <- creature(state, guid) do
      level
    else
      _ -> nil
    end
  end

  # Every unit id a reference names.
  defp units(state, key, who) do
    case who do
      :self ->
        List.wrap(owner_of(state, key)) |> Enum.filter(&is_integer/1)

      :target ->
        List.wrap(target_of(state, owner_of(state, key)))

      guid when is_integer(guid) ->
        [guid]

      {:spawned, tag} ->
        case Scripts.get(scripts(state), key) do
          %{spawned: sp} ->
            sp
            |> Map.get(tag, [])
            |> Enum.filter(&Map.has_key?(state.zone_creatures.creatures, &1))

          _ ->
            []
        end

      {:creature_id, id} ->
        for c <- Creatures.list(state.zone_creatures),
            c.entity.creature_id == id,
            c.ai.state != :dead,
            do: c.entity.guid

      {:alive, inner} ->
        # Not the corpses: a creature killed by this very hit is dead before its own death hooks have run.
        for guid <- units(state, key, inner),
            match?(%{ai: %{state: ai}} when ai != :dead, state.zone_creatures.creatures[guid]),
            do: guid

      :players ->
        Map.keys(state.player_info)

      {:players_in_range, r} ->
        players_in_range(state, owner_of(state, key), r)

      list when is_list(list) ->
        Enum.flat_map(list, &units(state, key, &1))

      %{guid: guid} ->
        [guid]

      nil ->
        []
    end
  end

  defp one(state, key, who), do: state |> units(key, who) |> List.first()

  # `{:hide_from, player, who}` / `{:show_to, player, who}`: each unit of `who` leaves (or comes back
  # into) each player's view, for them alone.
  defp per_viewer(state, key, player, who, kind, effect) do
    for(p <- units(state, key, player), unit <- units(state, key, who), do: {p, unit})
    |> Enum.reduce(state, fn {p, unit}, state -> effect.(state, {kind, p, unit}) end)
  end

  defp target_of(state, guid) when is_integer(guid) do
    case state.zone_creatures.creatures[guid] do
      %{ai: %{target_guid: t}} when is_integer(t) -> t
      _ -> nil
    end
  end

  defp target_of(_state, _guid), do: nil

  defp players_in_range(state, guid, range) when is_integer(guid) do
    center = unit_position(state, guid)

    for {pg, _} <- state.player_info,
        %Entity{position: pp, health: h} <- [state.entities[pg]],
        (h || 0) > 0,
        center != nil and Context.distance(pp, center) <= range,
        do: pg
  end

  defp players_in_range(_state, _guid, _range), do: []

  defp unit_position(state, guid) do
    case state.entities[guid] do
      %Entity{position: p} ->
        p

      nil ->
        case Creatures.get(state.zone_creatures, guid, now()) do
          %{entity: %{position: p}} -> p
          nil -> nil
        end
    end
  end

  defp creature(state, guid), do: Creatures.get(state.zone_creatures, guid, now())

  defp update_creatures(state, guids, fun),
    do: %{
      state
      | zone_creatures: Enum.reduce(guids, state.zone_creatures, &Creatures.update(&2, &1, fun))
    }

  defp player_view(state, guid) do
    with %{} = info <- state.player_info[guid],
         %Entity{} = e <- state.entities[guid],
         do: Context.player_view(e, info)
  end

  defp player_view_of_creature(state, guid) do
    case creature(state, guid) do
      %{entity: _} = c -> Context.creature_view(c)
      nil -> nil
    end
  end

  # -- packets ---------------------------------------------------------------------------

  defp send_packet(state, guid, %module{} = packet) do
    with %{connection: conn} <- state.player_info[guid],
         do: Connection.send_packet(conn, module.opcode(), encode(packet))
  end

  defp to_viewers(guid, %module{} = packet) do
    case CreatureViewers.viewers(guid) do
      [] ->
        :ok

      viewers ->
        data = encode(packet)
        Enum.each(viewers, &Connection.send_packet(&1, module.opcode(), data))
    end
  end

  # The client's id of a visual effect played on a unit: the same for its start and its end.
  defp visual_effect_key(guid, visual_effect_id),
    do: :erlang.phash2({guid, visual_effect_id}, 0x7FFFFFFE) + 1

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp now, do: System.monotonic_time(:millisecond)
end
