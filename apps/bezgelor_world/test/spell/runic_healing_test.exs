defmodule BezgelorWorld.Spell.RunicHealingTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, RunicHealing, SupportEffects, Vital}
  alias BezgelorWorld.Zone.BoardTrail

  @on_start 69_704
  @base 38_507
  @tier_seven 49_583
  @tier_eight 49_584
  @surged_tier_eight 52_715
  @position {100.0, 0.0, 100.0}

  test "the stationary window begins after the last position change, not a fixed cast snapshot" do
    assert RunicHealing.stationary?(nil, 0)
    refute RunicHealing.stationary?(1_000, 1_000 + BoardTrail.stop_ms() - 1)
    assert RunicHealing.stationary?(1_000, 1_000 + BoardTrail.stop_ms())
  end

  test "only Runic Healing's primary normal and surged heals gain the stationary multiplier" do
    stationary = player()
    moving = %{stationary | runic_stationary?: false}
    without_startup = %{stationary | auras: []}

    for spell4 <- [@base, @tier_eight, @surged_tier_eight] do
      assert [%{id: row} = effect] =
               Enum.filter(Store.get_spell4_effects(spell4), &(&1.effectType == 10))

      ordinary = healed(effect, spell4, moving)
      assert ordinary > 0

      assert healed(effect, spell4, stationary) in (trunc(ordinary * 1.15) - 1)..(trunc(
                                                                                    ordinary *
                                                                                      1.15
                                                                                  ) + 1)

      assert healed(effect, spell4, without_startup) == ordinary
      assert healed(%{effect | id: row + 1}, spell4, stationary) == ordinary
    end
  end

  test "Tier 8 Focus is modified before scaling and reevaluated for each paid phase" do
    stationary = player()
    moving = %{stationary | runic_stationary?: false}
    efficient = %{stationary | properties: %{135 => 0.8}}

    for spell4 <- [@tier_eight, @surged_tier_eight] do
      assert [%{vital: 15, amount: 8}] = Vital.costs(spell4, efficient)
      assert [%{vital: 15, amount: 16}] = Vital.costs(spell4, moving)
    end

    assert [%{vital: 15, amount: 16}] = Vital.costs(@tier_seven, stationary)
    assert [%{vital: 15, amount: 16}] = Vital.costs(@tier_eight, %{stationary | auras: []})

    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: @tier_eight}, stationary, 0)

    assert {_, _, _, [10, 16, 16, 10]} =
             Enum.reduce([stationary, moving, moving, stationary], {caster, actions, 0, []}, fn
               unit, {caster, actions, t, costs} ->
                 assert [{:schedule, delay, cast_id}] =
                          Enum.filter(actions, &match?({:schedule, _, _}, &1))

                 at = t + delay
                 {caster, actions} = Caster.execute(caster, cast_id, unit, at, world())
                 assert [cost] = for({:modify_vital, _, 15, n} <- actions, do: -n)
                 {caster, actions, at, costs ++ [cost]}
             end)
  end

  defp healed(effect, id, unit) do
    target = %{unit | guid: 2, health: 1, max_health: 100_000}

    {_, actions} =
      SupportEffects.heal_target(effect, 1, target, %{id: id}, unit,
        now: 0,
        crit: false,
        random: &roll/2
      )

    assert [amount] = for({:heal, 2, amount} <- actions, do: amount)
    amount
  end

  defp player do
    %{
      guid: 1,
      type: :player,
      entity_type: 20,
      class: 7,
      level: 50,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      health: 1_000,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      alive?: true,
      auras: [@on_start],
      properties: %{36 => 500.0},
      abilities: [],
      action_set: [],
      vitals: %{15 => 1_000.0},
      runic_stationary?: true
    }
  end

  defp world do
    %{
      units_near: fn _, _ -> [] end,
      unit: fn _ -> nil end,
      random: &roll/2,
      effect_id: fn -> 1 end
    }
  end

  defp roll(95, 103), do: 100
  defp roll(_low, high), do: high - 1
end
