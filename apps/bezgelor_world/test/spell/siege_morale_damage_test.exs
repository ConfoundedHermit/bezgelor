defmodule BezgelorWorld.Spell.SiegeMoraleDamageTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, DamageCalculator}
  alias BezgelorWorld.Zone.{PlayerAuras, PlayerResources}

  @target %{guid: 1}
  @info %{character: %{level: 10}, properties: %{35 => 105.0}}
  @victim %{level: 10, health: 1_000, max_health: 1_000, shield: 0, properties: %{}}
  @relentless_strikes 177_056
  @quick_draw 99_526
  @gamma_rays 69_127
  @kinetic_rage 79_757
  @morale [
    {53_269, 0.95},
    {53_270, 0.90},
    {53_271, 0.85},
    {53_261, 0.90},
    {53_262, 0.80},
    {53_263, 0.70}
  ]

  for {spell, factor} <- @morale do
    test "Morale spell #{spell} reduces outgoing damage and healing once" do
      spell = unquote(spell)
      factor = unquote(factor)
      plain = player(@info)
      affected = player(apply_buff(@info, spell, 1))

      for property <- [141, 142, 143, 162] do
        assert_in_delta affected.properties[property], factor, 0.000_001
      end

      for id <- [@relentless_strikes, @quick_draw, @gamma_rays] do
        {:ok, effect} = Store.get(:spell4_effects, id)
        expected = trunc(DamageCalculator.base_value(plain, @victim, effect) * factor)
        assert hit(affected, effect) == expected
      end
    end
  end

  test "Exhausted does not cancel the independent melee bonus from ten Kinetic Rage stacks" do
    plain = player(@info)
    {:ok, effect} = Store.get(:spell4_effects, @relentless_strikes)
    base = DamageCalculator.base_value(plain, @victim, effect)

    for {spell, factor} <- [{53_271, 0.85}, {53_263, 0.70}] do
      exhausted = apply_buff(@info, spell, 1)
      raging = Enum.reduce(2..11, exhausted, &apply_buff(&2, @kinetic_rage, &1))
      assert hit(player(raging), effect) == trunc(base * factor * 1.05)

      {cleared, _, _} = PlayerAuras.remove(raging, @target.guid, {:spell4, spell}, :removed)
      assert hit(player(cleared), effect) == trunc(base * 1.05)
    end
  end

  defp apply_buff(info, spell_id, cast) do
    {:ok, spell} = Store.get(:spells, spell_id)
    target = %{unit: @target, effects: []}

    for effect <- Store.get_spell4_effects(spell_id), effect.effectType == 11, reduce: info do
      info ->
        {[%{effects: [_]}], [{:apply_aura, _, aura}], []} =
          AuraEffects.apply(
            effect,
            cast * 1_000_000 + effect.id,
            target,
            0,
            spell,
            @target,
            {[target], [], []}
          )

        {info, _, _} = PlayerAuras.apply(info, @target.guid, Map.put(aura, :cast_id, cast), cast)
        info
    end
  end

  defp player(info),
    do: %{
      type: :player,
      level: 10,
      health: 1_000,
      max_health: 1_000,
      properties: PlayerResources.effective_properties(info)
    }

  defp hit(attacker, effect) do
    random = fn
      95, 103 -> 100
      _low, high -> high - 1
    end

    assert {:hit, %{adjusted_damage: amount}} =
             DamageCalculator.calculate(attacker, @victim, effect, random: random)

    amount
  end
end
