defmodule BezgelorWorld.Scripts.DominionReserves do
  @moduledoc """
  Create Projection (Spell4 33665, Dominion Reserves 6440) sends a RavelSignal to
  retail's quest script. The zone-ability fallback supplies the nearest eligible
  target. Spawn its client-table projection beside it, then credit the source NPC
  once through the ordinary quest-unit path.
  """
  use BezgelorWorld.Script, spell: 33_665

  alias BezgelorWorld.Script.Context

  @copies %{29_056 => 29_398, 29_057 => 29_400, 29_058 => 29_401}
  # The RavelSignal lasts 3 s. Retail's clone placement and lifetime are unknown.
  @duration_ms 3_000
  @offset_m 1.5

  @impl true
  def on_cast(player, _spell, [unit], ctx) do
    with %{creature_id: source, position: {x, y, z}, rotation: {yaw, _, _}} <-
           Context.creature(ctx, unit),
         {:ok, copy} <- Map.fetch(@copies, source) do
      tag = {:projection, player, unit}
      projection = {:spawned, tag}
      beside = {x + :math.cos(yaw) * @offset_m, y, z - :math.sin(yaw) * @offset_m}

      [
        {:spawn, copy, beside, tag: tag, yaw: yaw},
        {:set_flags, projection,
         %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
        {:use_unit, player, unit},
        {:timer, tag, @duration_ms}
      ]
    else
      _ -> :ok
    end
  end

  def on_cast(_player, _spell, _targets, _ctx), do: :ok

  @impl true
  def on_timer({:projection, _, _} = tag, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
end
