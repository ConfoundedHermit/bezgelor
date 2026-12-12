defmodule BezgelorWorld.Spell.TacticianTest do
  @moduledoc """
  The Esper AMP Tactician (57745, report 2302, issue 1700).

  Client data: tooltip text 500944, "Standing still for $(spell=77183.lasdata00)s grants an Empower
  and a Bastion", and the buff's own (500957) "... while standing still". The AMP proxies 77183 on
  being taken (a Proxy with a 1 s delay that gives the buff 57746). Its Proc rows: trigger 11 casts
  77179 (SpellForceRemove of 57746 and 77183), trigger 214 casts 77183 again. The server fired
  neither, so the buff stayed while the Esper moved.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  @pos {1000.0, 10.0, 1000.0}
  @amp 57_745
  @buff 57_746

  setup do
    {zone, _world_id} = start_zone()

    player =
      enter_player(zone, 1, position: @pos, health: 100_000, class: 3, level: 50, report: false)

    {:ok, zone: zone, player: player}
  end

  defp buffed?(ctx) do
    zone_state(ctx.zone).player_info[ctx.player]
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.any?(&(&1.spell4_id == @buff))
  end

  defp take_amp(ctx) do
    cast(ctx.zone, ctx.player, {:spell4, @amp}, ctx.player, 90)
    eventually(fn -> buffed?(ctx) end, 5_000, "no Tactician buff after standing still")
  end

  # A few steps, about as often as a client reports them (every 250 ms).
  defp walk(ctx, steps) do
    {x, y, z} = @pos

    for n <- 1..steps do
      move(ctx.zone, ctx.player, {x + n * 1.5, y, z})
      Process.sleep(250)
    end
  end

  test "moving takes the buff away", ctx do
    take_amp(ctx)
    walk(ctx, 3)
    refute buffed?(ctx)
  end

  test "standing still again gives it back", ctx do
    take_amp(ctx)
    walk(ctx, 3)
    refute buffed?(ctx)
    eventually(fn -> buffed?(ctx) end, 5_000, "no Tactician buff after stopping")
  end

  test "it stays off while the Esper keeps moving", ctx do
    take_amp(ctx)
    walk(ctx, 10)
    refute buffed?(ctx)
  end

  test "the buff is back about 1.5 s after the Esper stops", ctx do
    take_amp(ctx)
    walk(ctx, 3)
    refute buffed?(ctx)
    t0 = System.monotonic_time(:millisecond)
    eventually(fn -> buffed?(ctx) end, 5_000, "no Tactician buff after stopping")
    ms = System.monotonic_time(:millisecond) - t0
    IO.puts("TACTICIAN_BACK_MS=#{ms}")
    assert ms in 1_000..2_300
  end

  test "position jitter at rest does not take the buff away", ctx do
    take_amp(ctx)
    {x, y, z} = @pos

    for n <- 1..8 do
      move(ctx.zone, ctx.player, {x + rem(n, 2) * 0.001, y, z})
      Process.sleep(250)
    end

    assert buffed?(ctx)
  end
end
