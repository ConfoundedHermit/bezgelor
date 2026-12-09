defmodule BezgelorWorld.Spell.PowerHitterStackTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Auras, DamageCalculator}
  alias BezgelorWorld.Zone.{PlayerAuras, PlayerResources}

  @guid 0x2000_0001
  @empower 60_889
  @cornered 60_974
  @player %{character: %{level: 50}, properties: %{127 => 1.5, 141 => 1.0}}

  test "Empower raises critical severity per stack, refreshes at the cap, and expires together" do
    info =
      Enum.reduce(1..5, @player, fn cast, info ->
        now = (cast - 1) * 1_000
        count = min(cast, 4)
        {info, _, _} = apply_buff(info, @empower, 147_730, cast, now)

        assert [%{stacks: ^count, expires_at: expires_at}] = Map.values(info.auras)
        assert expires_at == now + 10_000
        assert_in_delta severity(info), 1.5 + count * 0.05, 0.000001
        assert landed_damage(info, 1.0) == {1, 1_500 + 50 * count}
        info
      end)

    assert {^info, [], _} = PlayerAuras.expire(info, @guid, 13_999)

    assert {%{auras: remaining} = expired, [{:to_all, :server_spell_buff_remove, _}], _} =
             PlayerAuras.expire(info, @guid, 14_000)

    assert remaining == %{}
    assert severity(expired) == 1.5
    assert landed_damage(expired, 1.0) == {1, 1_500}
  end

  test "reducing Empower's count reduces the bonus without starting another timer" do
    {info, _, _} = apply_buff(@player, @empower, 147_730, 1, 0)
    {info, _, _} = apply_buff(info, @empower, 147_730, 2, 1_000)

    # Exercise the existing stack update directly. Empower has no retail row that removes one stack.
    assert {auras, [{:stacks, %{cast_id: 2}, 1}]} = Auras.set_stack_count(info.auras, @empower, 1)
    assert [%{expires_at: 11_000}] = Map.values(auras)
    assert_in_delta severity(%{info | auras: auras}), 1.55, 0.000001
  end

  test "the nonstacking Cornered buff refreshes without increasing its modifier" do
    {info, _, _} = apply_buff(@player, @cornered, 148_109, 1, 0)
    assert_in_delta PlayerResources.effective_properties(info)[141], 1.095, 0.000001

    assert landed_damage(@player, 0.0) == {2, 1_000}
    assert landed_damage(info, 0.0) == {2, 1_094}

    {info, _, _} = apply_buff(info, @cornered, 148_109, 2, 1_000)
    assert [%{stacks: 1, expires_at: 11_000}] = Map.values(info.auras)
    assert landed_damage(info, 0.0) == {2, 1_094}
    assert_in_delta PlayerResources.effective_properties(info)[141], 1.095, 0.000001
  end

  test "reapplying Empower at its deadline starts a new stack before the zone sweeps" do
    {info, _, _} = apply_buff(@player, @empower, 147_730, 1, 0)
    {info, _, _} = apply_buff(info, @empower, 147_730, 2, 1_000)

    {fresh, packets, changes} = apply_buff(info, @empower, 147_730, 3, 11_000)
    assert [%{cast_id: 3, stacks: 1, expires_at: 21_000}] = Map.values(fresh.auras)
    assert [{:removed, %{cast_id: 2, stacks: 2}, :expired}, {:added, %{cast_id: 3}}] = changes.events
    assert [{:to_all, :server_spell_buff_remove, _}] = packets
    assert_in_delta severity(fresh), 1.55, 0.000001
  end

  defp landed_damage(info, crit_chance) do
    properties =
      info
      |> PlayerResources.effective_properties()
      |> Map.merge(%{102 => crit_chance, 154 => 0.0})

    attacker = %{type: :player, level: 50, properties: properties}

    victim = %{
      level: 50,
      health: 10_000,
      properties: %{101 => 0.0, 105 => 0.0, 157 => 0.0, 164 => 0.0}
    }

    effect = %{effectType: 8, damageType: 1, dataBits00: 0x3F80_0000, dataBits01: 1_000}

    random = fn
      95, 103 -> 100
      _low, high -> high - 1
    end

    assert {:hit, hit} = DamageCalculator.calculate(attacker, victim, effect, random: random)
    {hit, damage} = DamageCalculator.land(victim, hit)
    {hit.combat_result, damage}
  end

  defp severity(info) do
    unit = %{level: info.character.level, properties: PlayerResources.effective_properties(info)}
    DamageCalculator.rating_percent(unit, 47)
  end

  defp apply_buff(info, spell_id, effect_id, cast, now) do
    {:ok, spell} = Store.get(:spells, spell_id)
    effect = Enum.find(Store.get_spell4_effects(spell_id), &(&1.id == effect_id))
    unit = %{guid: @guid}
    target = %{unit: unit, effects: []}

    assert {_, [{:apply_aura, @guid, aura}], []} =
             AuraEffects.apply(effect, cast, target, 0, spell, unit, {[target], [], []})

    PlayerAuras.apply(info, @guid, Map.put(aura, :cast_id, cast), now)
  end
end
