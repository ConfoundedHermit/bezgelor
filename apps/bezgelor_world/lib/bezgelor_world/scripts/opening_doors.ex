defmodule BezgelorWorld.Scripts.OpeningDoors do
  @moduledoc """
  The playable ending of Dominion Opening Doors (8870), in Exo-Lab Prime.

  The client's Genesis Prime event (444) supplies the chamber, Drusera, datacube,
  return and escape objectives. Retail footage shows the quest still pending after
  the Genesis Chamber conversation and datacube, and achieved after the rescue
  at the lab's exit (Bog Otter, "WildStar World Story - Ep 1 - Opening Doors",
  17:18 to 20:22, E7QR8vuJqHA). The escape marker, WorldLocation2 38712, is also
  where this instance starts. It must not count until the player comes back from
  the chamber. This adaptation uses the retail dialogue and evacuation, without
  the earlier lab encounters or the closing cinematic.

  Each quest holder gets their own instance of the event tracker. The active
  retail TalkTo row gives the client its Drusera prompt. Group members can share
  the map without sharing a conversation, datacube or quest credit.
  """
  use BezgelorWorld.Script, map: 2173, kind: :instanced_map

  alias BezgelorData.{PublicEvents, Store}
  alias BezgelorWorld.{Progress, PublicEvent, Teleporters}
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context

  @quest 8870
  @objective 15_939
  @world 2173
  @event 444
  @enter 1755
  @speak 1756
  @cube 1757
  @return 1759
  @escape 1770
  @sequence [@enter, @speak, @cube, @return, @escape]

  @lab_pad 38_959
  @chamber_pad 38_984
  @exit 38_712
  @drusera 48_318
  @real_cube 48_447
  @fake_cube 48_448
  @check_ms 250
  @rescue_ms 4_000
  @talk_range 6.0
  @cube_range 6.0

  @definition %{
    sequence: Enum.map(@sequence, &[&1]),
    locations: %{
      @enter => @lab_pad,
      @speak => 39_028,
      @cube => 39_027,
      @return => @chamber_pad,
      @escape => @exit
    }
  }

  # Keep the location fallback when the client event data needed by the script is unavailable.
  def scripted_objective?(@objective), do: Teleporters.enabled?() and event_template() != nil
  def scripted_objective?(_id), do: false

  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_add_to_map(%{type: :player, guid: guid} = player, ctx) do
    case state(ctx)[guid] do
      %PublicEvent{} = event ->
        if quest_active?(ctx, guid) do
          # The full teleport reloads the client even when both pads are in this map instance.
          packet =
            PublicEvent.start_packet(event, PublicEvent.team_of(event, guid), Context.now(ctx))

          [{:packet, guid, packet}, {:timer, :check, @check_ms}]
        else
          {[], Map.delete(state(ctx), guid)}
        end

      _ ->
        start(player, ctx)
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_objective_update(player, @quest, 1, _count, ctx), do: start(player, ctx)
  def on_objective_update(_player, _quest, _index, _count, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid, position: position}, ctx) do
    runs = state(ctx)

    # Internal pad transfers call transfer_out, then re-add the player to this same instance.
    if match?(%PublicEvent{}, runs[guid]) and
         (near_marker?(position, @lab_pad, 10.0) or near_marker?(position, @chamber_pad, 10.0)) do
      :ok
    else
      {[{:cancel_timer, {:evacuate, guid}}], Map.delete(runs, guid)}
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: guid}, @quest, new, _old, ctx) when new != 1 do
    case Map.pop(state(ctx), guid) do
      {nil, _} ->
        :ok

      {run, runs} ->
        {_event, out} = PublicEvent.leave(event_of(run), guid, :left_area)
        {[{:cancel_timer, {:evacuate, guid}} | packets(out, guid)], runs}
    end
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  defp start(%{guid: guid} = player, ctx) do
    runs = state(ctx)

    with %{kind: :micro} <- Context.instance(ctx),
         false <- Map.has_key?(runs, guid),
         true <- quest_active?(ctx, guid),
         true <- Teleporters.enabled?(),
         %{} = template <- event_template() do
      {event, _} = PublicEvent.new(template, @definition, Context.now(ctx))
      participant = %{player | class: player.class || 0, path: player.path || 0}
      {event, out} = PublicEvent.join(%{event | reward_type: 0}, participant, Context.now(ctx))
      intro = [{:talking_head, guid, 6593}, {:timer, :check, @check_ms}]
      {packets(out, guid) ++ intro, Map.put(runs, guid, event)}
    else
      _ -> :ok
    end
  end

  @impl true
  def on_activate(%{guid: guid, alive?: true} = player, %{creature_id: id} = unit, kind, ctx) do
    with %PublicEvent{} = event <- state(ctx)[guid],
         true <- quest_active?(ctx, guid) do
      cond do
        kind == :interact and id == @drusera and active?(event, @speak) and
            near_unit?(player, unit, @talk_range) ->
          advance(ctx, guid, event, @speak, [{:talking_head, guid, reveal()}])

        {id, kind} in [{@real_cube, :plain}, {@fake_cube, :activate}] and
          active?(event, @cube) and near_unit?(player, unit, @cube_range) ->
          # The undiscovered model has the activation spell, but the real model owns Datacube 575.
          if id == @fake_cube,
            do: Progress.publish(player.character_id, {:activate, @real_cube, 0, :plain})

          advance(ctx, guid, event, @cube, [{:talking_head, guid, {:text, 442_874, @drusera}}])

        true ->
          :ok
      end
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:check, _data, ctx) do
    {actions, runs} =
      Enum.reduce(state(ctx), {[], %{}}, fn {guid, event}, {actions, runs} ->
        {next, out} = check(ctx, guid, event)
        runs = if next == nil, do: runs, else: Map.put(runs, guid, next)
        {actions ++ out, runs}
      end)

    active_run? = Enum.any?(Context.players(ctx), &Map.has_key?(runs, &1.guid))
    timer = if active_run?, do: [{:timer, :check, @check_ms}], else: []
    {actions ++ timer, runs}
  end

  def on_timer({:evacuate, guid}, _data, ctx) do
    with {:rescuing, event} <- state(ctx)[guid],
         %{alive?: true} <- Context.player(ctx, guid),
         true <- quest_active?(ctx, guid) do
      case step(event, @escape, guid, Context.now(ctx)) do
        {%PublicEvent{status: :success}, out} ->
          finish = [{:advance_objective, guid, @objective, 1}, {:leave_instance, guid}]
          {packets(out, guid) ++ finish, Map.delete(state(ctx), guid)}

        {event, out} ->
          {packets(out, guid), Map.put(state(ctx), guid, event)}
      end
    else
      # If the player died while the rescue was playing, allow another attempt.
      _ ->
        case state(ctx)[guid] do
          {:rescuing, event} -> {[], Map.put(state(ctx), guid, event)}
          _ -> :ok
        end
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp check(ctx, guid, run) do
    player = Context.player(ctx, guid)

    cond do
      player == nil ->
        {run, []}

      not quest_active?(ctx, guid) ->
        {_event, out} = PublicEvent.leave(event_of(run), guid, :left_area)
        {nil, packets(out, guid)}

      not player.alive? or match?({:rescuing, _}, run) ->
        {run, []}

      active?(run, @enter) and in_chamber?(player.position) ->
        check_step(ctx, guid, run, @enter)

      active?(run, @return) and near_marker?(player.position, @lab_pad, 6.0) ->
        check_step(ctx, guid, run, @return)

      active?(run, @escape) and near_marker?(player.position, @exit, 3.0) ->
        {{:rescuing, run},
         [
           {:talking_head, guid, {:text, 443_127, @drusera}},
           {:timer, {:evacuate, guid}, @rescue_ms}
         ]}

      true ->
        {run, []}
    end
  end

  defp check_step(ctx, guid, event, objective) do
    {event, out} = step(event, objective, guid, Context.now(ctx))
    {event, packets(out, guid)}
  end

  defp advance(ctx, guid, event, objective, extra) do
    {event, out} = step(event, objective, guid, Context.now(ctx))
    {packets(out, guid) ++ extra, Map.put(state(ctx), guid, event)}
  end

  defp step(event, objective, guid, now) do
    {event, out} = PublicEvent.advance(event, objective, 1, now, guid)
    {event, updates} = PublicEvent.tick(event, now)
    {event, out ++ updates}
  end

  # Each event has exactly one member. Don't forward event reward or spawn actions.
  defp packets(out, guid) do
    Enum.flat_map(out, fn
      {:send, ^guid, packet} -> [{:packet, guid, packet}]
      {:members, packet} -> [{:packet, guid, packet}]
      _ -> []
    end)
  end

  defp event_of({:rescuing, event}), do: event
  defp event_of(event), do: event

  defp active?(event, id), do: match?(%{status: :active}, event.objectives[id])

  defp quest_active?(ctx, guid) do
    case Context.quest_log(ctx, guid) do
      %QuestLog{} = log -> QuestLog.objective_active?(log, @quest, 2)
      _ -> false
    end
  end

  defp event_template do
    with %{world_id: @world, objectives: objectives} = template <- PublicEvents.template(@event),
         selected = Enum.filter(objectives, &(&1.id in @sequence)),
         true <- Enum.sort(Enum.map(selected, & &1.id)) == @sequence do
      %{template | objectives: selected}
    else
      _ -> nil
    end
  end

  defp marker(id) do
    case Store.get_world_location(id) do
      {:ok, %{worldId: @world, position0: x, position1: y, position2: z}} -> {x, y, z}
      _ -> nil
    end
  end

  defp near_marker?(position, id, radius) do
    case marker(id) do
      nil -> false
      where -> Context.distance(position, where) <= radius
    end
  end

  # The chamber is a separate floor, about 600 m below the lab. Accept its
  # approach too, so a player who relogs down here needn't use both pads again.
  defp in_chamber?({x, y, z}) do
    case marker(@chamber_pad) do
      {px, py, pz} -> abs(y - py) <= 30.0 and Context.distance({x, py, z}, {px, py, pz}) <= 300.0
      _ -> false
    end
  end

  defp near_unit?(player, %{alive?: true} = unit, range),
    do: Context.distance(player.position, unit.position) <= range

  defp near_unit?(_player, _unit, _range), do: false

  defp reveal, do: for(id <- 442_871..442_873, do: {:text, id, @drusera})
end
