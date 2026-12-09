defmodule BezgelorWorld.Spell.RuinBonusTest do
  use ExUnit.Case

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster}

  @ruin_tier_eight 59_506
  @ruin_bonus 76_001
  @damage_immunity_spell 54_246
  @damage_immunity_effect 128_273

  for {mode, stealthed?, damage_row} <- [{"normal", false, 142_557}, {"stealthed", true, 230_142}] do
    test "Tier 8 Ruin awards one stack for each eligible target on a #{mode} cast" do
      caster = %{
        guid: 1,
        type: :player,
        class: 5,
        race: 1,
        sex: 0,
        level: 50,
        faction: 166,
        stealthed?: unquote(stealthed?)
      }

      world = %{effect_id: fn -> System.unique_integer([:positive]) end}
      immune = creature(2) |> with_sergeant_immunity(world)
      eligible = creature(3)
      evading = creature(4) |> Map.put(:evading?, true)
      script_shielded = creature(5) |> Map.put(:invulnerable?, true)
      targets = Enum.map([immune, eligible, evading, script_shielded], &%{unit: &1, flags: 4, effects: []})
      {:ok, spell} = Store.get(:spells, @ruin_tier_eight)

      {_, actions, proxies} =
        spell.id
        |> Store.get_spell4_effects()
        |> Enum.reduce({targets, [], []}, &Caster.run_effect(&1, spell, caster, &2, world))

      dots = for {:apply_aura, guid, %{type: 8, effect_id: row}} <- actions, do: {guid, row}
      assert dots == [{eligible.guid, unquote(damage_row)}]

      grants = for %{spell4_id: @ruin_bonus, target_id: guid} <- proxies, do: guid
      assert grants == [eligible.guid]
    end
  end

  defp with_sergeant_immunity(unit, world) do
    {:ok, spell} = Store.get(:spells, @damage_immunity_spell)
    {:ok, row} = Store.get(:spell4_effects, @damage_immunity_effect)
    guid = unit.guid
    target = %{unit: unit, flags: 1, effects: []}

    assert {_, [{:apply_aura, ^guid, aura}], []} =
             Caster.run_effect(row, spell, unit, {[target], [], []}, world)

    assert aura.effect_immunity == 8
    {auras, _} = Auras.add(Auras.new(), aura, 0)
    Map.put(unit, :effect_immunities, Auras.effect_immunities(auras))
  end

  defp creature(guid) do
    %{
      guid: guid,
      type: :creature,
      entity_type: 0,
      alive?: true,
      faction: 171,
      level: 50,
      health: 100_000
    }
  end
end
