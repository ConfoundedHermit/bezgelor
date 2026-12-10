defmodule BezgelorWorld.Spell.ThresholdTest do
  @moduledoc """
  Threshold (multi-tap) spells in the Caster: Relentless Strikes (Spell4 32078,
  thresholdTime 4000 ms, Spell4Thresholds 32079 then 32080) and Rampage (58524,
  8 s cooldown, three follow-ups). Every packet is checked against the client's
  parser.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerSpellCooldownStart
  alias BezgelorWorld.Spell.{Caster, Charges, PropertyModifiers}
  alias BezgelorWorld.Zone.SpecHooks

  @relentless_base 18309
  @rampage_base 37968
  @rampage 58524
  # Enough Kinetic Energy (Vital 6) for Rampage, which needs 250.
  @unit %{
    guid: 0x2000_0001,
    position: {1.0, 2.0, 3.0},
    rotation: {1.5, 0.0, 0.0},
    vitals: %{6 => 1000.0}
  }

  defp press(caster, base, now) do
    {caster, actions} = Caster.cast(caster, %{spell4_base_id: base}, @unit, now)

    for {_, opcode, payload} <- actions,
        is_binary(payload),
        ClientOracle.available?(),
        do: assert({^opcode, :ok} = {opcode, ClientOracle.accepts?(opcode, payload)})

    # Run the cast (instant) so it's no longer pending.
    caster =
      Enum.reduce(actions, caster, fn
        {:schedule, _delay, id}, caster -> elem(Caster.execute(caster, id, @unit, now), 0)
        _, caster -> caster
      end)

    {caster, actions}
  end

  defp ops(actions), do: for(a <- actions, do: elem(a, 1))

  # Press and report which spell4 the press cast (from its pending entry).
  defp cast_spell(caster, base, now), do: cast_spell_as(caster, base, now, @unit)

  defp cast_spell_as(caster, base, now, unit) do
    {caster, actions} = Caster.cast(caster, %{spell4_base_id: base}, unit, now)
    spell = for({:schedule, _delay, id} <- actions, do: caster.pending[id].spell4.id) |> List.first()
    {caster, actions, spell}
  end

  test "Relentless Strikes chains 32078 -> 32079 -> 32080, then starts over" do
    {c, a, spell} = cast_spell(Caster.new(), @relentless_base, 0)
    assert spell == 32078
    assert :server_spell_threshold_start in ops(a)
    assert {:schedule_threshold, 4000, 32078} in a

    {c, a, spell} = cast_spell(c, @relentless_base, 800)
    assert spell == 32079
    assert :server_spell_threshold_update in ops(a)
    assert c.pending |> Map.values() |> Enum.any?(&(&1.root_spell4_id == 32078))

    {c, a, spell} = cast_spell(c, @relentless_base, 1600)
    assert spell == 32080

    assert [:server_spell_threshold_update, :server_spell_threshold_clear] =
             Enum.filter(
               ops(a),
               &(&1 in [:server_spell_threshold_update, :server_spell_threshold_clear])
             )

    {_c, a, spell} = cast_spell(c, @relentless_base, 2400)
    assert spell == 32078
    assert :server_spell_threshold_start in ops(a)
  end

  test "the window expires: ThresholdClear, and the next press starts over" do
    {c, _a, _} = cast_spell(Caster.new(), @relentless_base, 0)

    assert {^c, []} = Caster.threshold_expired(c, 32078, 3_999)
    {c, a} = Caster.threshold_expired(c, 32078, 4_000)
    assert [:server_spell_threshold_clear] = ops(a)

    {_c, _a, spell} = cast_spell(c, @relentless_base, 4_100)
    assert spell == 32078
  end

  test "Rampage's cooldown starts when its window closes, not on the first press" do
    {c, a} = press(Caster.new(), @rampage_base, 0)
    refute :server_spell_cooldown_start in ops(a)

    # Still inside the window: the second press is Rampage 2, not a cooldown rejection.
    {c, a} = press(c, @rampage_base, 600)
    refute :server_spell_cast_result in ops(a)

    {c, a} = Caster.threshold_expired(c, 58524, 4_000)
    assert [:server_spell_threshold_clear, :server_spell_cooldown_start] = ops(a)

    {_c, a} = Caster.cast(c, %{spell4_base_id: @rampage_base}, @unit, 5_000)
    assert [:server_spell_cast_result] = ops(a)
  end

  test "Rampage's last tap applies the current Cooldown Reduction without changing the GCD or recharge" do
    caster = rampage_before_final_tap()
    now = 1_800

    for {unit, duration} <- rampage_cooldowns() do
      {closed, actions, 71_126} = cast_spell_as(caster, @rampage_base, now, unit)

      assert_rampage_cooldown(closed, actions, now, duration)
      assert Caster.global_cooldown_until(closed) == now + 500
      assert closed.charges == caster.charges
    end
  end

  test "Rampage's window expiry applies the current Cooldown Reduction without changing the GCD or recharge" do
    caster = rampage_before_final_tap()
    now = 4_000

    for {unit, duration} <- rampage_cooldowns() do
      {closed, actions} = Caster.threshold_expired(caster, @rampage, unit, now)

      assert_rampage_cooldown(closed, actions, now, duration)
      assert closed.global_cooldowns == caster.global_cooldowns
      assert closed.charges == caster.charges
    end
  end

  defp rampage_before_final_tap do
    # Leave a real Warrior charge recharge pending while the RapidTap window closes.
    {:ok, tremor} = Store.get_spell4_for_tier(21_806, 5)
    {charges, [_, {:schedule_recharge, 7_500, 21_806, _}]} = Charges.use(%{}, tremor, 0)

    {caster, _, @rampage} = cast_spell(%Caster{charges: charges}, @rampage_base, 0)
    {caster, _, 66_987} = cast_spell(caster, @rampage_base, 600)
    {caster, _, 71_125} = cast_spell(caster, @rampage_base, 1_200)
    assert caster.cooldowns == %{}
    caster
  end

  defp rampage_cooldowns do
    # The same ranks as the Atomic Surge wire test, applied after the window opens.
    auras =
      for spell <- SpecHooks.amp_spells([95, 96, 97]),
          %{effectType: 11, dataBits00: 136} = effect <- Store.get_spell4_effects(spell),
          do: %{modifier: PropertyModifiers.from_effect(effect)}

    assert length(auras) == 3
    properties = PropertyModifiers.apply(%{136 => 1.0}, auras, 15)
    [{@unit, 8_000}, {Map.put(@unit, :properties, properties), 6_800}]
  end

  defp assert_rampage_cooldown(caster, actions, now, duration) do
    assert caster.thresholds == %{}
    assert caster.cooldowns == %{@rampage => now + duration}
    assert :server_spell_threshold_clear in ops(actions)

    expected =
      ClientOracle.encode(ServerSpellCooldownStart, %ServerSpellCooldownStart{
        spell4_id: @rampage,
        time_remaining_ms: duration
      })

    assert [expected] ==
             for({:to_caster, :server_spell_cooldown_start, payload} <- actions, do: payload)

    refute List.keyfind(actions, :schedule_recharge, 0)
  end

  test "Rampage needs at least 250 Kinetic Energy or Overdrive to start, not to continue" do
    poor = %{@unit | vitals: %{6 => 249.0}}

    {_c, a} =
      Caster.cast(Caster.new(), %{spell4_base_id: @rampage_base, client_cast_id: 3}, poor, 0)

    # CastResult CasterVitalCostResource1 (0x33), and nothing started.
    assert [{:to_caster, :server_spell_cast_result, payload}] = a
    if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(:server_spell_cast_result, payload))

    assert payload ==
             ClientOracle.encode(
               BezgelorProtocol.Packets.World.ServerSpellCastResult,
               %BezgelorProtocol.Packets.World.ServerSpellCastResult{
                 client_spell_cast_unique_id: 3,
                 spell4_id: 58524,
                 cast_result: 0x33
               }
             )

    eligible = [{250, []}, {251, []}, {249, [42_908]}, {250, [42_908]}, {251, [42_908]}]

    for {energy, auras} <- eligible do
      unit = Map.merge(@unit, %{auras: auras, vitals: %{6 => energy}})
      {c, _a, spell} = cast_spell_as(Caster.new(), @rampage_base, 0, unit)
      assert spell == 58524

      # Later taps in the opened chain need neither Kinetic Energy nor Overdrive.
      {_c, _a, spell} = cast_spell_as(c, @rampage_base, 600, poor)
      assert spell == 66987
    end
  end

  test "all threshold packets parse in the client" do
    {c, a1} = press(Caster.new(), @relentless_base, 0)
    {c, a2} = press(c, @relentless_base, 800)
    {_c, a3} = press(c, @relentless_base, 1600)
    assert length(a1 ++ a2 ++ a3) > 6
  end
end
