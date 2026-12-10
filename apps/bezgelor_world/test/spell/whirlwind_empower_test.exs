defmodule BezgelorWorld.Spell.WhirlwindEmpowerTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster}
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @whirlwind_tier_four 48_298
  @empower 79_671
  @kick 58_591
  @pos {1_000.0, 10.0, 1_000.0}

  test "six deflected Tier 4 pulses grant no Empower" do
    target = pulse_target(2, %{properties: %{101 => 1.0}})

    grants =
      for _ <- 1..6, grant <- deflected_pulse(target), do: grant

    assert grants == []
  end

  test "each upgraded pulse grants Empower only for its own targets that were hit" do
    deflecting = pulse_target(2, %{properties: %{101 => 1.0}})
    hit = pulse_target(3)
    immune = pulse_target(4, %{effect_immunities: MapSet.new([8])})
    absorbed = pulse_target(5, %{absorb: 1_000})

    for spell_id <- 57_603..57_607 do
      {actions, grants} = pulse(spell_id, [deflecting, hit, immune, absorbed])

      assert [{:damage, 3, hit_damage, _}, {:damage, 5, 0, _}] =
               Enum.filter(actions, &match?({:damage, _, _, _}, &1))

      assert hit_damage > 0
      assert [{:avoided, 2, 1, _}] = Enum.filter(actions, &match?({:avoided, _, _, _}, &1))
      assert Enum.map(grants, & &1.target_id) == [3, 5]
    end
  end

  for {targets, label} <- [{1, "one target"}, {2, "two targets"}] do
    test "Tier 4 Whirlwind builds Empower on #{label} until a different direct hit" do
      {zone, world} = start_zone()
      player = enter_player(zone, 13_410, class: 1, level: 50, position: @pos, health: 100_000)

      enemies =
        for n <- 1..unquote(targets) do
          spawn_creature(world, ahead(@pos, 0.0, n + 1), level: 50, health: 100_000)
        end

      baseline = physical_damage(zone_state(zone).player_info[player])
      Instance.change_vital(zone, player, 6, 1_000)
      cast(zone, player, {:spell4, @whirlwind_tier_four})
      eventually(fn -> Caster.casting?(zone_state(zone).player_info[player].caster) end)

      finished =
        eventually(fn ->
          info = zone_state(zone).player_info[player]
          if not Caster.casting?(info.caster), do: info
        end)

      # Six pulses, up to ten stacks, with one stack per surviving target hit.
      count = min(6 * unquote(targets), 10)
      assert Auras.stack_counts(finished.auras)[@empower] == count
      assert_in_delta physical_damage(finished), baseline + 0.05 * count, 0.000_001

      [target | _] = enemies
      before_kick = creature(zone, target).entity.health
      assert before_kick < 100_000
      cast(zone, player, {:spell4, @kick}, target, 2)
      eventually(fn -> creature(zone, target).entity.health < before_kick end, 1_000)

      eventually(
        fn -> @empower not in Auras.spell_ids(zone_state(zone).player_info[player].auras) end,
        1_000
      )

      assert physical_damage(zone_state(zone).player_info[player]) == baseline
    end
  end

  defp deflected_pulse(target) do
    {actions, grants} = pulse(57_603, [target])
    assert [{:avoided, 2, 1, _}] = Enum.filter(actions, &match?({:avoided, _, _, _}, &1))
    refute Enum.any?(actions, &match?({:damage, _, _, _}, &1))
    grants
  end

  defp pulse(spell_id, victims) do
    {:ok, spell} = Store.get(:spells, spell_id)
    caster = %{guid: 1, type: :player, class: 1, race: 1, sex: 0, faction: 166, level: 10}
    targets = Enum.map(victims, &%{flags: 4, unit: &1, effects: []})
    world = %{random: &pulse_roll/2, effect_id: fn -> System.unique_integer([:positive]) end}

    {_, actions, proxies} =
      spell_id
      |> Store.get_spell4_effects()
      |> Enum.reduce({targets, [], []}, &Caster.run_effect(&1, spell, caster, &2, world))

    {actions, Enum.filter(proxies, &(&1.spell4_id == @empower))}
  end

  defp pulse_roll(95, 103), do: 100
  defp pulse_roll(low, _high), do: low

  defp pulse_target(guid, attrs \\ %{}) do
    Map.merge(
      %{
        guid: guid,
        type: :creature,
        entity_type: 0,
        alive?: true,
        faction: 171,
        level: 10,
        health: 1_000,
        max_health: 1_000,
        shield: 0,
        max_shield: 0,
        properties: %{}
      },
      attrs
    )
  end

  defp physical_damage(info), do: Map.get(PlayerResources.effective_properties(info), 141, 1.0)
end
