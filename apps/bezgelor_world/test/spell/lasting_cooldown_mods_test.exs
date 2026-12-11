defmodule BezgelorWorld.Spell.LastingCooldownModsTest do
  @moduledoc """
  A ModifySpellCooldown row with a duration (or flags 0x2) stays on its holder and shortens
  cooldowns as they start (client 0x14046a890, `Spell:GetCooldownTime`): AMPs such as Well Equipped
  and timed reductions (#1625). Only rows that cannot lengthen a cooldown are kept.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster, CooldownModifier}

  # Kick: Spell4 58591 (base 38017), a 20 s cooldown.
  @kick 38017
  @kick_cooldown 20_000
  # Well Equipped (Warrior AMP): x0.9 on shared cooldown ids 130-132 and group 452.
  @well_equipped 59_192
  # Technician (Engineer rune): sets groups 311 and 282 to 1 s and 10 s (mode 3).
  @technician 82_687
  # The test spell "Reduce GCD by 50%" for 10 s: its selector 3 id 127 is a shared id of the abilities.
  @unit %{guid: 0x2000_0001, position: {1.0, 2.0, 3.0}, rotation: {1.5, 0.0, 0.0}}

  defp cooldown_after(unit, now \\ 1_000) do
    {caster, [_, {:schedule, _, cast_id}]} = Caster.cast(Caster.new(), %{spell4_base_id: @kick}, unit, now)
    {caster, _} = Caster.execute(caster, cast_id, unit, now)
    caster.cooldowns[58_591] - now
  end

  defp effects(spell4_id), do: Enum.filter(Store.get_spell4_effects(spell4_id), &(&1.effectType == 0x49))

  test "a unit with no lasting modifier starts the table cooldown" do
    assert cooldown_after(@unit) == @kick_cooldown
    assert cooldown_after(Map.put(@unit, :cooldown_mods, [])) == @kick_cooldown
  end

  test "a lasting x0.5 modifier on the spell shortens the cooldown as it starts" do
    unit = Map.put(@unit, :cooldown_mods, [{:modify_cooldown, 0, @kick, 0, 0.5}])
    assert cooldown_after(unit) == 10_000
  end

  test "a lasting modifier of another spell leaves it alone" do
    unit = Map.put(@unit, :cooldown_mods, [{:modify_cooldown, 0, 1, 0, 0.5}])
    assert cooldown_after(unit) == @kick_cooldown
  end

  test "the switch off gives the table cooldown back" do
    Application.put_env(:bezgelor_world, :lasting_cooldown_mods, false)
    on_exit(fn -> Application.put_env(:bezgelor_world, :lasting_cooldown_mods, true) end)
    unit = Map.put(@unit, :cooldown_mods, [{:modify_cooldown, 0, @kick, 0, 0.5}])
    assert cooldown_after(unit) == @kick_cooldown
  end

  test "fold: mode 0 is taken from the original base, the last one wins; 1.5 gives the base; 2 adds and floors at 0" do
    assert CooldownModifier.fold(1000, 1, [{:modify_cooldown, 4, 0, 0, 0.5}, {:modify_cooldown, 4, 0, 0, 0.8}]) == 800
    assert CooldownModifier.fold(1000, 1, [{:modify_cooldown, 4, 0, 0, 1.5}]) == 1000
    assert CooldownModifier.fold(1000, 1, [{:modify_cooldown, 4, 0, 2, -300.0}]) == 700
    assert CooldownModifier.fold(1000, 1, [{:modify_cooldown, 4, 0, 2, -3000.0}]) == 0
  end

  test "Well Equipped's rows (lasting, x0.9) are kept as auras; Technician's set-to rows are not" do
    rows = effects(@well_equipped)
    assert rows != []
    assert Enum.all?(rows, &AuraEffects.handles?/1)
    assert Enum.all?(rows, &AuraEffects.shortens_cooldown?/1)

    technician = effects(@technician)
    assert technician != []
    refute Enum.any?(technician, &AuraEffects.handles?/1)
  end

  defp land(spell4_id, caster) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    targets = [%{flags: 1, unit: caster, effects: []}]
    world = %{effect_id: fn -> 7 end, random: fn low, _ -> low end}

    for row <- effects(spell4_id), reduce: {targets, [], []} do
      acc -> Caster.run_effect(row, spell4, caster, acc, world, %{})
    end
  end

  @player %{guid: 1, type: :player, entity_type: 20, health: 100, max_health: 100, faction: 166, alive?: true}

  test "an applied Well Equipped row lands as an aura and Auras.cooldown_mods lists it" do
    {_targets, actions, _} = land(@well_equipped, @player)

    auras = for {:apply_aura, 1, aura} <- actions, do: aura
    assert auras != []
    assert Enum.all?(auras, &match?({:modify_cooldown, _, _, 0, _}, &1.cooldown_mod))
    assert_in_delta elem(hd(auras).cooldown_mod, 4), 0.9, 0.001

    {held, _} = Auras.add(Auras.new(), Map.merge(hd(auras), %{cast_id: 1}), 0)
    assert [{:modify_cooldown, _, _, 0, _}] = Auras.cooldown_mods(held)
    assert Auras.cooldown_mods(Auras.new()) == []
  end

  # Power Strike's GCD counter 54337 (row 128560) carries caster persistence 19411 (in combat): the
  # aura is held back out of that state, the instant change of running cooldowns is not.
  test "a row whose caster persistence is unmet keeps its instant part and holds back only its aura" do
    {_targets, actions, _} = land(54_337, @player)

    refute Enum.any?(actions, &match?({:apply_aura, _, _}, &1))
    assert [{:modify_cooldown, 3, 107, 0, _}] = Enum.filter(actions, &match?({:modify_cooldown, _, _, _, _}, &1))
  end
end
