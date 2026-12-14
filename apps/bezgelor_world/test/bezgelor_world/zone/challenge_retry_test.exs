defmodule BezgelorWorld.Zone.ChallengeRetryTest do
  @moduledoc """
  Player report 1078: a challenge that timed out before any tier was reached (Licking Lolli-Lopps,
  Celestion) went on the 30-minute cooldown, so the Retry button in the failed-challenge panel was
  refused with CooldownActive. A failure with no tier reached now allows an immediate retry. A
  failure after a tier was reached keeps the cooldown (`Challenge.fail/4`, designed, switch
  `:challenge_retry_without_tier`).
  """
  # The retry setting is shared across the application.
  use ExUnit.Case, async: false

  alias BezgelorProtocol.Packets.World.{ServerChallengeResult, ServerChallengeUpdate}
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.Challenge

  @arachnicide 252
  @gronyx 77
  @duration_ms 300_000
  @cooldown_ms 1_800_000
  @area_fail_ms 10_000

  @moduletag retry: true
  setup %{retry: enabled} do
    previous = Application.fetch_env!(:bezgelor_world, :challenge_retry_without_tier)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :challenge_retry_without_tier, previous)
    end)

    Application.put_env(:bezgelor_world, :challenge_retry_without_tier, enabled)
  end

  # Keep send order and read the flags and remaining times from the actual writers.
  defp written(out) do
    for {:send, %module{} = packet} <- out do
      {:ok, writer} = module.write(packet, PacketWriter.new())
      read(module, PacketReader.new(PacketWriter.to_binary(writer)))
    end
  end

  defp read(ServerChallengeResult, r) do
    {:ok, id, r} = PacketReader.read_bits(r, 14)
    {:ok, code, r} = PacketReader.read_bits(r, 5)
    {:ok, data, _} = PacketReader.read_uint32(r)
    {:result, id, code, data}
  end

  defp read(ServerChallengeUpdate, r) do
    {:ok, 1, r} = PacketReader.read_uint32(r)
    {:ok, id, r} = PacketReader.read_bits(r, 14)
    # Type, nine u32 fields through CompletionCount, then Unlocked.
    {:ok, _, r} = PacketReader.read_bits(r, 4 + 9 * 32 + 1)
    {:ok, active, r} = PacketReader.read_bit(r)
    {:ok, cooldown, r} = PacketReader.read_bit(r)
    {:ok, _left_area, r} = PacketReader.read_bit(r)
    {:ok, active_ms, r} = PacketReader.read_uint32(r)
    {:ok, _total_active, r} = PacketReader.read_uint32(r)
    {:ok, cooldown_ms, _} = PacketReader.read_uint32(r)
    {:update, id, active: {active, active_ms}, cooldown: {cooldown, cooldown_ms}}
  end

  defp started(now) do
    {s, _} = Challenge.unlock(%Challenge{}, @arachnicide, now)
    {s, _} = Challenge.activate(s, @arachnicide, now, %{force: true})
    s
  end

  test "a challenge that times out with no tier reached can be started again at once" do
    now = 1_000_000
    {s, expired} = Challenge.tick(started(now), now + @duration_ms + 1, %{})
    refute Challenge.active?(s, @arachnicide)

    assert written(expired) == [
             {:result, @arachnicide, 4, 0},
             {:update, @arachnicide, active: {0, 0}, cooldown: {0, 0}}
           ]

    {s, out} = Challenge.activate(s, @arachnicide, now + @duration_ms + 2, %{touched: true})
    assert Challenge.active?(s, @arachnicide)

    assert written(out) == [
             {:update, @arachnicide, active: {1, @duration_ms}, cooldown: {0, 0}},
             {:result, @arachnicide, 1, 0}
           ]
  end

  @tag retry: false
  test "with :challenge_retry_without_tier false a failure with no tier keeps the cooldown, as before" do
    now = 1_000_000
    {s, expired} = Challenge.tick(started(now), now + @duration_ms + 1, %{})
    refute Challenge.active?(s, @arachnicide)

    assert written(expired) == [
             {:result, @arachnicide, 4, 0},
             {:update, @arachnicide, active: {0, 0}, cooldown: {1, @cooldown_ms}}
           ]

    {s, out} = Challenge.activate(s, @arachnicide, now + @duration_ms + 2, %{touched: true})
    refute Challenge.active?(s, @arachnicide)
    assert written(out) == [{:result, @arachnicide, 11, 0}]
  end

  test "a failure after a tier was reached keeps the 30-minute cooldown" do
    # Grinding Up Gronyx has three tiers and an area restriction in Algoroc.
    inside = %{zones: [786, 13]}
    {s, _} = Challenge.unlock(%Challenge{}, @gronyx, 0)
    {s, _} = Challenge.activate(s, @gronyx, 0, inside)

    s =
      Enum.reduce(1..3, s, fn kill, s ->
        {s, _} = Challenge.event(s, {:kill, 21_001, [2248]}, kill * 1_000, inside)
        s
      end)

    assert s.active[@gronyx].tier == 1
    {s, warning} = Challenge.tick(s, 4_000, %{zones: [13]})
    assert s.active[@gronyx].area_fail_at == 4_000 + @area_fail_ms
    assert [{:update, @gronyx, _}, {:result, @gronyx, 12, 0}] = written(warning)

    expired_at = 4_000 + @area_fail_ms
    {s, failed} = Challenge.tick(s, expired_at, %{zones: [13]})
    refute Challenge.active?(s, @gronyx)
    assert s.records[@gronyx].cooldown_until == expired_at + @cooldown_ms

    assert written(failed) == [
             {:result, @gronyx, 5, 0},
             {:update, @gronyx, active: {0, 0}, cooldown: {1, @cooldown_ms}}
           ]

    {s, out} = Challenge.activate(s, @gronyx, expired_at + 1, inside)
    refute Challenge.active?(s, @gronyx)
    assert written(out) == [{:result, @gronyx, 11, 0}]
  end
end
