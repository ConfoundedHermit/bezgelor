defmodule BezgelorWorld.Zone.ChallengeFallDamageTest do
  @moduledoc """
  GitHub #1709: Careful Descent (415, "Reach the base of the Canopy Tree without taking damage from
  falling") could be completed after a fall that hurt. Nothing told the challenge about the fall.
  `Challenge.fall_damage/2` fails the running challenges whose text forbids it (415 is the only one
  in the client's tables; designed, switch `:challenge_fall_damage_fails`).
  """
  use ExUnit.Case, async: false

  alias BezgelorProtocol.Packets.World.ServerChallengeResult
  alias BezgelorWorld.Challenge

  @careful_descent 415
  @arachnicide 252

  defp started(id, now) do
    {s, _} = Challenge.unlock(%Challenge{}, id, now)
    {s, _} = Challenge.activate(s, id, now, %{force: true})
    s
  end

  test "taking fall damage fails Careful Descent, and a retry is allowed at once" do
    now = 1_000_000
    s = started(@careful_descent, now)
    assert Challenge.active?(s, @careful_descent)

    {s, out} = Challenge.fall_damage(s, now + 5_000)

    refute Challenge.active?(s, @careful_descent)
    assert Enum.any?(out, &match?({:send, %ServerChallengeResult{result: :generic_fail}}, &1))

    {s, _} = Challenge.activate(s, @careful_descent, now + 6_000, %{touched: true})
    assert Challenge.active?(s, @careful_descent)
  end

  test "other challenges are not affected by a fall" do
    now = 1_000_000
    s = started(@careful_descent, now)
    {s, _} = Challenge.unlock(s, @arachnicide, now)
    {s, _} = Challenge.activate(s, @arachnicide, now, %{force: true})
    assert Challenge.active?(s, @arachnicide)

    {s, _} = Challenge.fall_damage(s, now + 1)
    assert Challenge.active?(s, @arachnicide)
    refute Challenge.active?(s, @careful_descent)
  end

  test "with the switch off a fall changes nothing" do
    Application.put_env(:bezgelor_world, :challenge_fall_damage_fails, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :challenge_fall_damage_fails) end)
    now = 1_000_000
    s = started(@careful_descent, now)

    assert {^s, []} = Challenge.fall_damage(s, now + 1)
  end
end
