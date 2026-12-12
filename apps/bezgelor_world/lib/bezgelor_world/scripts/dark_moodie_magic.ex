defmodule BezgelorWorld.Scripts.DarkMoodieMagic do
  @moduledoc """
  The Ancient Skeletons of Dark Moodie Magic (5501) in Witchrock Catacombs.
  Their Creature2 descriptions and the objective's TargetGroup 7690 identify
  an ordinary and a final holdout skeleton. The trigger and sequence are
  designed. See docs/design/designed-values.md.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Script.Context

  @quest 5501
  @skeleton 23_775
  @final 23_790
  @tag :ancient_skeleton
  # WorldLocation2 17531 at the floor height of the captured Altar Focus.
  @cave {-5515.402832, -918.9, -1700.503418}
  @start_radius 30.0
  # Leave room to fight at range without despawning an active skeleton.
  @keep_radius 50.0
  @check_ms 3_000
  # The two WorldLocation2 points after the objective marker (17532 and 17533).
  @first_position {-5527.537109, -918.454651, -1694.439331}
  @final_position {-5498.103027, -918.667603, -1708.780518}

  @impl true
  def on_load(_ctx), do: [{:timer, :check, @check_ms}]

  @impl true
  def on_timer(:check, _data, ctx), do: check(ctx) ++ [{:timer, :check, @check_ms}]

  @impl true
  def on_enter_zone(_player, _world_zone_id, ctx), do: check(ctx)

  @impl true
  def on_unit_death(%{creature_id: @skeleton, guid: guid}, _killer, ctx) do
    if guid in Context.spawned(ctx, @tag) and eligible_player?(ctx, @keep_radius),
      do: [spawn(@final, @final_position)],
      else: []
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defp check(ctx) do
    alive? =
      Enum.any?(Context.spawned(ctx, @tag), fn guid ->
        match?(%{alive?: true}, Context.creature(ctx, guid))
      end)

    cond do
      alive? and not eligible_player?(ctx, @keep_radius) ->
        [{:despawn, {:alive, {:spawned, @tag}}}]

      not alive? and eligible_player?(ctx, @start_radius) ->
        [spawn(@skeleton, @first_position)]

      true ->
        []
    end
  end

  defp eligible_player?(ctx, radius) do
    Enum.any?(Context.players_in_range(ctx, @cave, radius), fn player ->
      Context.quest_state(ctx, player.guid, @quest) == 1
    end)
  end

  defp spawn(creature, position), do: {:spawn, creature, position, %{tag: @tag}}
end
