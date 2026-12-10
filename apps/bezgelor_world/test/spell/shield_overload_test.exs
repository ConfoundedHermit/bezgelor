defmodule BezgelorWorld.Spell.ShieldOverloadTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DamageCalculator, EffectCoverage}

  @overload 64

  for {name, base, rank, child, effect, duration} <- [
        {"Unstable Anomaly T4", 20_639, 5, 70_005, 176_991, 4_500},
        {"Dematerialize T8", 25_735, 9, 63_522, 179_393, 4_000},
        {"Phlebotomize T4", 23_268, 5, 60_044, 193_409, 2_600}
      ] do
    test "#{name} starts reaching the overload row at the upgraded rank" do
      {:ok, base} = Store.get_spell4_for_tier(unquote(base), 1)
      {:ok, prior} = Store.get_spell4_for_tier(unquote(base), unquote(rank) - 1)
      {:ok, ranked} = Store.get_spell4_for_tier(unquote(base), unquote(rank))
      assert overload_rows(base.id) == []
      assert overload_rows(prior.id) == []

      effect_id = unquote(effect)
      child = unquote(child)
      duration = unquote(duration)

      assert [%{id: ^effect_id, spellId: ^child, durationTime: ^duration} = row] =
               overload_rows(ranked.id)

      assert_overload(row, 2)
    end
  end

  test "Phlebotomize keeps the same overload at the highest rank" do
    {:ok, highest} = Store.get_spell4_for_tier(23_268, 9)

    assert [%{id: 193_413, spellId: 60_053, durationTime: 2_600} = row] =
             overload_rows(highest.id)

    assert_overload(row, 2)
  end

  test "Meltdown applies the four-second overload to its area targets" do
    assert [%{id: 147_229, spellId: 60_796, durationTime: 4_000} = row] = overload_rows(60_796)
    assert_overload(row, 4)
  end

  test "Ripsaw overloads eligible area targets from displayed Tier 4 through Tier 8" do
    {:ok, base} = Store.get_spell4_for_tier(47_091, 1)
    {:ok, prior} = Store.get_spell4_for_tier(47_091, 4)
    assert overload_rows(base.id) == []
    assert overload_rows(prior.id) == []

    for tier <- 5..9 do
      {:ok, %{id: spell4_id}} = Store.get_spell4_for_tier(47_091, tier)
      effect_id = 210_212 + tier - 5

      assert [%{id: ^effect_id, spellId: ^spell4_id, durationTime: 3_000} = row] =
               overload_rows(spell4_id)

      assert_overload(row, 4)
    end
  end

  test "a disabled ordinary shield absorbs nothing even with capacity available" do
    victim = %{shield: 80, max_shield: 100, properties: %{175 => 0.5}}
    hit = %{adjusted_damage: 60, shield_absorb_amount: 0, absorbed_amount: 0}

    assert %{adjusted_damage: 30, shield_absorb_amount: 30} =
             DamageCalculator.apply_shield(victim, hit)

    overloaded = Map.put(victim, :shield_overloaded?, true)
    assert DamageCalculator.apply_shield(overloaded, hit) == hit
  end

  defp assert_overload(row, flags) do
    other_flags = if flags == 2, do: 4, else: 2
    caster = %{guid: 1}
    target = %{unit: %{guid: 2}, flags: flags, effects: []}
    other = %{unit: %{guid: 3}, flags: other_flags, effects: []}

    immune = %{
      unit: %{guid: 4, effect_immunities: MapSet.new([@overload])},
      flags: flags,
      effects: []
    }

    %{id: id, spellId: child, durationTime: duration} = row

    assert {[_target, ^other, ^immune], [{:apply_aura, 2, aura}], []} =
             Caster.run_effect(row, %{id: child}, caster, {[target, other, immune], [], []})

    assert %{effect_id: ^id, type: @overload, duration: ^duration} = aura
  end

  defp overload_rows(spell4_id) do
    [spell4_id]
    |> EffectCoverage.closure()
    |> Enum.flat_map(&Store.get_spell4_effects/1)
    |> Enum.filter(&(&1.effectType == @overload))
  end
end

defmodule BezgelorWorld.Spell.ShieldOverloadZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @caster_id 77_643
  @target_id 77_644
  @position {1000.0, 10.0, 1000.0}
  @dematerialize 63_522
  @dematerialize_overload 179_393
  @ripsaw_t3 70_021
  @ripsaw_t4 70_022
  @ripsaw_overload 210_212
  @pistol_shot 435

  test "Dematerialize temporarily bypasses ordinary shields, then they absorb again" do
    assert_shield_bypass(4, @dematerialize, @dematerialize_overload, nil)
  end

  test "Ripsaw's Tier 4 upgrade bypasses shields until the overload expires" do
    assert_shield_bypass(1, @ripsaw_t4, @ripsaw_overload, @ripsaw_t3)
  end

  defp assert_shield_bypass(class, spell, effect_id, prior_spell) do
    {{world, instance} = zone, _world} = start_zone()
    caster = enter_player(zone, @caster_id, class: class, level: 50, position: @position)

    victim =
      enter_player(zone, @target_id,
        level: 50,
        position: ahead(@position, 0.0, 4.0),
        faction: 167,
        health: 100_000
      )

    Instance.pvp(
      zone,
      {:setup,
       %{
         match_id: world,
         map_id: 27,
         world_id: world,
         teams: %{@caster_id => 0, @target_id => 1},
         names: %{@caster_id => "Caster", @target_id => "Target"},
         prep_ms: 1_000,
         match_ms: 60_000,
         wave_ms: 60_000
       }}
    )

    Instance.pvp(zone, {:state, :in_progress})

    via = Instance.via_tuple(world, instance)

    :sys.replace_state(via, fn state ->
      state =
        update_in(state.player_info[caster].properties, &Map.merge(&1, %{29 => 0.0, 154 => 0.0}))

      state =
        update_in(
          state.player_info[victim].properties,
          &Map.merge(&1, %{
            33 => 0.0,
            41 => 10_000,
            58 => 0.0,
            101 => 0.0,
            164 => 0.0,
            175 => 1.0,
            176 => 0.0
          })
        )

      put_in(state.player_info[victim].shield, 10_000)
    end)

    if prior_spell do
      health = player(zone, victim).health
      shield = shield(zone, victim)
      trigger(zone, caster, prior_spell, victim)
      eventually(fn -> shield(zone, victim) < shield end)
      assert player(zone, victim).health == health
      refute Enum.any?(Instance.spell_state(zone, victim).auras, &(&1.effect_id == effect_id))
    end

    health = player(zone, victim).health
    shield = shield(zone, victim)
    trigger(zone, caster, spell, victim)

    aura =
      eventually(fn ->
        Instance.spell_state(zone, victim).auras
        |> Enum.find(&(&1.effect_id == effect_id))
      end)

    assert aura.remaining_ms > 0
    eventually(fn -> player(zone, victim).health < health or shield(zone, victim) < shield end)
    shield = shield(zone, victim)
    assert shield > 0
    health = player(zone, victim).health

    trigger(zone, caster, @pistol_shot, victim)
    eventually(fn -> player(zone, victim).health < health end)
    assert shield(zone, victim) == shield
    health = player(zone, victim).health

    :sys.replace_state(via, fn state ->
      put_in(
        state.player_info[victim].auras[aura.effect_unique_id].expires_at,
        System.monotonic_time(:millisecond) - 1
      )
    end)

    trigger(zone, caster, @pistol_shot, victim)
    eventually(fn -> shield(zone, victim) < shield end)
    assert player(zone, victim).health == health
  end

  defp trigger(zone, caster, spell, target),
    do:
      Instance.cast_spell(zone, caster, %{
        spell4_id: spell,
        target_id: target,
        user_initiated: false
      })

  defp shield(zone, guid), do: PlayerResources.shield(zone_state(zone).player_info[guid])
end
