defmodule BezgelorWorld.Spell.ThreatControlTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster, DamageCalculator, Unit}

  @source %{
    guid: 0x2000_0001,
    type: :player,
    entity_type: 20,
    faction: 166,
    level: 3,
    health: 1_000,
    max_health: 1_000,
    alive?: true,
    shield: 0,
    max_shield: 0,
    properties: %{}
  }
  @bystander %{@source | guid: 0x2000_0002}
  @creature %{
    guid: 0x4000_0001,
    creature_id: nil,
    faction: 171,
    level: 3,
    health: 1_000,
    max_health: 1_000,
    position: {0.0, 0.0, 0.0},
    rotation: {0.0, 0.0, 0.0},
    properties: %{}
  }
  @damage %{
    effectType: 8,
    damageType: 1,
    dataBits00: 1_065_353_216,
    parameterType00: 10,
    parameterValue00: 40.0
  }

  test "the three Intimidate kits match threat without carrying Taunt's damage factor" do
    # Atomic Surge, Razor Storm's child, and Hyper Wave all use AdditionalData 171.
    for {spell_id, effect_id} <- [{32_351, 60_906}, {44_602, 102_872}, {41_275, 93_300}] do
      aura = control_aura(spell_id, effect_id)
      assert %{cc_state: 13, threat_match: true} = aura
      assert (aura[:damage_factor] || 1.0) == 1.0
    end
  end

  test "an older export missing the CC data still applies Taunt and Pacify states" do
    missing_id = 0xFFFF_FFFF
    assert is_nil(Store.cc_state_additional_data(missing_id))

    for {spell_id, effect_id, cc} <- [{32_351, 60_906, 13}, {32_342, 128_674, 13}, {41_603, 94_862, 14}] do
      aura = control_aura(spell_id, effect_id, %{dataBits07: missing_id})
      assert %{cc_state: ^cc} = aura
      refute Map.has_key?(aura, :threat_match)
      refute Map.has_key?(aura, :damage_factor)
    end
  end

  test "ranked Taunts use their own mitigation and do not acquire Intimidate's threat match" do
    # Tier 9 Plasma Blast uses AdditionalData 241. Ranked Code Red uses 233
    # (which has dataInt00 set just like Intimidate, but is still a Taunt).
    for {spell_id, effect_id, factor} <- [{49_864, 118_409, 0.65}, {55_095, 131_413, 0.59}] do
      aura = control_aura(spell_id, effect_id)
      assert %{cc_state: 13, damage_factor: damage_factor} = aura
      refute aura[:threat_match]
      assert_in_delta damage_factor, factor, 0.000_001
    end
  end

  test "Plasma Blast Taunt reduces the NPC's hits on other targets until the aura expires" do
    now = System.monotonic_time(:millisecond)
    aura = control_aura(32_342, 128_674)
    plain = damage(creature_unit(), @bystander, now)
    assert plain > 0
    attacker = creature_with_aura(aura, now)

    assert damage(attacker, @source, now) == plain
    assert damage(attacker, @bystander, now + aura.duration - 1) == round(plain * 0.75)
    assert damage(attacker, @bystander, now + aura.duration) == plain
  end

  test "Fade Out and Calm Pacify reduce the attacker's damage to their source only" do
    now = System.monotonic_time(:millisecond)
    plain = damage(creature_unit(), @source, now)
    assert plain > 0

    for {spell_id, effect_id} <- [{33_081, 77_810}, {41_603, 94_862}] do
      aura = control_aura(spell_id, effect_id)
      attacker = creature_with_aura(aura, now)

      assert damage(attacker, @source, now + aura.duration - 1) == round(plain * 0.75)
      assert damage(attacker, @bystander, now) == plain
      assert damage(attacker, @source, now + aura.duration) == plain
    end
  end

  test "a delayed hit uses the attacker's control states at impact, not launch" do
    now = System.monotonic_time(:millisecond)
    aura = control_aura(32_342, 128_674)
    caster = creature_with_aura(aura, now)
    plain = damage(creature_unit(), @bystander, now)

    assert {:hit, %{adjusted_damage: ^plain} = roll} =
             DamageCalculator.calculate(caster, @bystander, @damage,
               random: &fixed/2,
               now: now,
               defer_hit: true,
               defer_shield: true
             )

    hit = %{
      roll: roll,
      caster: caster,
      effect: @damage,
      spell4: %{id: 1},
      source: %{spell4_id: 1, root_spell4_id: 0},
      pvp_factor: 1.0,
      announce_cast_id: nil
    }

    assert dealt(Caster.resolve_hit(@bystander, hit, now: now, threat_control: [])) == plain

    assert dealt(
             Caster.resolve_hit(@bystander, hit, now: now, threat_control: caster.threat_control)
           ) ==
             round(plain * 0.75)
  end

  test "an existing damage-over-time effect respects newly applied Pacify through its deadline" do
    now = System.monotonic_time(:millisecond)
    caster = creature_unit()
    plain = damage(caster, @source, now)

    dot = %{
      effect_unique_id: 1,
      periodic: %{kind: :damage, effect: @damage, spell4: %{id: 1}, caster: caster}
    }

    aura = control_aura(41_603, 94_862)
    live = creature_with_aura(aura, now)
    opts = [random: &fixed/2, threat_control: live.threat_control]

    assert dealt(Caster.periodic_tick(dot, @source, [now: now + aura.duration - 1] ++ opts)) ==
             round(plain * 0.75)

    assert dealt(Caster.periodic_tick(dot, @source, [now: now + aura.duration] ++ opts)) == plain
  end

  defp control_aura(spell_id, effect_id, overrides \\ %{}) do
    {:ok, spell} = Store.get(:spells, spell_id)
    effect = Store.get_spell4_effects(spell_id) |> Enum.find(&(&1.id == effect_id)) |> Map.merge(overrides)
    unit = creature_unit()
    target = %{unit: unit, effects: []}

    assert {_, [{:apply_aura, _, aura}], []} =
             AuraEffects.apply(effect, 1, target, 0, spell, @source, {[target], [], []})

    aura
  end

  defp creature_with_aura(aura, now) do
    {auras, [{:added, _}]} = Auras.add(%{}, aura, now)
    creature_unit(auras)
  end

  defp creature_unit(auras \\ %{}) do
    Unit.from_creature(%{entity: @creature, ai: %{state: :idle}, auras: auras})
  end

  defp damage(attacker, victim, now) do
    assert {:hit, %{adjusted_damage: amount}} =
             DamageCalculator.calculate(attacker, victim, @damage, random: &fixed/2, now: now)

    amount
  end

  defp dealt(actions) do
    assert [amount] = for({:damage, _, amount, _} <- actions, do: amount)
    amount
  end

  defp fixed(95, 103), do: 100
  defp fixed(1, 10_000), do: 9_999
end
