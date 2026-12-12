defmodule BezgelorWorld.Scripts.HostileNegotiations do
  @moduledoc """
  Hostile Negotiations (5511): after sounding the horn, defeat the Falkrin at Bloodtalon Perch.
  The client names event 153, but has no event or objective rows for it. The quest's full text
  and TargetGroup 7900 supply the fight and its creatures, not the wave composition.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Script.Context

  @quest 5511
  @objective 8175
  @horn 23_991
  # Captured Q5511 Holdout Circle (23989), just southwest of the horn.
  @site {-4819.092, -896.5898, -1882.653}
  @radius 35.0
  @check_ms 2_000
  @waves %{first: [50_877, 50_878], second: [50_880, 50_881]}
  @offsets [{-4.0, 5.0}, {4.0, 5.0}]

  def handles?(objective_id), do: objective_id == @objective
  def attackers, do: @waves.first ++ @waves.second
  def site, do: %{world: 22, area_id: 587, position: @site}

  @impl true
  def on_load(_ctx), do: [{:timer, :check, @check_ms}]

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: @horn}, kind, ctx)
      when kind in [:activate, :plain] do
    if is_nil(state(ctx)) and guid in ready_players(ctx), do: {spawn_wave(:first), :first}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # Arrival starts combat, not quest credit. This also lets a player retry after a wipe or
  # a relog without having to use the already-completed horn again.
  @impl true
  def on_timer(:check, _data, ctx) do
    wave = state(ctx)
    tick = {:timer, :check, @check_ms}

    case {wave, ready_players(ctx)} do
      {nil, [_ | _]} -> {[tick | spawn_wave(:first)], :first}
      {wave, []} when not is_nil(wave) -> {[tick, {:despawn, {:alive, {:spawned, wave}}}], nil}
      _ -> [tick]
    end
  end

  @impl true
  def on_unit_death(%{type: :creature, guid: guid}, _killer, ctx) do
    with wave when not is_nil(wave) <- state(ctx),
         units = Context.spawned(ctx, wave),
         true <- guid in units,
         false <-
           Enum.any?(
             List.delete(units, guid),
             &match?(%{alive?: true}, Context.creature(ctx, &1))
           ) do
      case {wave, ready_players(ctx)} do
        {_, []} ->
          {[], nil}

        {:first, [_ | _]} ->
          {spawn_wave(:second), :second}

        {:second, players} ->
          {Enum.map(players, &{:advance_objective, &1, @objective, 1}), nil}
      end
    else
      _ -> :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defp ready_players(ctx) do
    for %{guid: guid} <- Context.players_in_range(ctx, @site, @radius),
        Context.quest_state(ctx, guid, @quest) == 1,
        Context.quest_objectives(ctx, guid, @quest) == [1, 0],
        do: guid
  end

  defp spawn_wave(wave) do
    {x, y, z} = @site

    for {creature, {dx, dz}} <- Enum.zip(Map.fetch!(@waves, wave), @offsets),
        do: {:spawn, creature, {x + dx, y, z + dz}, %{tag: wave, aggro: true}}
  end
end
