defmodule BezgelorWorld.Spell.AstralInfusionDefenseTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.{CombatCase, DefensiveEffectsCase}

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.PlayerResources

  @healer_id 3_731
  @origin {1_000.0, 10.0, 1_000.0}
  @yaw 1.5
  @recently_saved 77_637
  @damage_types [1, 2, 3]

  # Displayed Tier 8 is row index 9. The normal and surged rows share the 4%
  # damage reduction, but have distinct DelayDeath rows, heals, and absorbs.
  for {name, spell, save_row, heal_row, absorb} <- [
        {"normal", 49_737, 205_008, 205_000, 78_189},
        {"surged", 54_725, 205_009, 205_003, 78_198}
      ] do
    test "Tier 8 #{name} Astral Infusion mitigates hits on its recipient until expiry" do
      {zone, healer, ally, enemy} = actors()
      spell = unquote(spell)
      absorb = unquote(absorb)

      baseline = for school <- @damage_types, do: landed_damage(zone, enemy, ally, school)

      cast(zone, healer, {:spell4, spell}, ally)
      assert eventually(fn -> Enum.any?(auras(zone, ally), &(&1.spell4_id == absorb)) end)
      assert absorb_left(zone, ally) > 0

      mitigated = for school <- @damage_types, do: landed_damage(zone, enemy, ally, school)
      assert mitigated == Enum.map(baseline, &round(&1 * 0.96))
      assert Enum.all?(baseline, &(&1 > 0))
      refute Enum.any?(auras(zone, ally), &(&1.spell4_id == @recently_saved))

      expire_spell_auras(zone, ally, spell)
      expire_spell_auras(zone, ally, absorb)

      assert for(school <- @damage_types, do: landed_damage(zone, enemy, ally, school)) ==
               baseline
    end

    test "Tier 8 #{name} Astral Infusion saves and heals an ally on a lethal hit" do
      {zone, healer, ally, enemy} = actors()
      spell = unquote(spell)
      save_row = unquote(save_row)
      heal_row = unquote(heal_row)
      absorb = unquote(absorb)

      cast(zone, healer, {:spell4, spell}, ally)

      assert %{duration: 5_000, delay_death: %{mode: 1, hold_ms: 2_000}} =
               eventually(fn -> Enum.find(auras(zone, ally), &(&1.effect_id == save_row)) end)

      flush_sent()
      before_hit = System.monotonic_time(:millisecond)
      fixed_hit(zone, enemy, ally, 1, 100_000)

      assert %{death_held_until: deadline} = zone_state(zone).player_info[ally]
      assert deadline >= before_hit + 2_000
      assert deadline <= System.monotonic_time(:millisecond) + 2_000
      assert player(zone, ally).health > 0

      assert eventually(fn ->
               Enum.any?(auras(zone, ally), &(&1.spell4_id == @recently_saved))
             end)

      assert_saved_heal(ally, heal_row, deadline)
      assert player(zone, ally).health > 1
      assert absorb_left(zone, ally) > 0

      fixed_hit(zone, enemy, ally, 1, 100_000)
      assert player(zone, ally).health > 0
      assert zone_state(zone).player_info[ally].death_held_until == deadline

      expire_spell_auras(zone, ally, spell)
      expire_spell_auras(zone, ally, absorb)
      assert eventually(fn -> System.monotonic_time(:millisecond) >= deadline end)

      fixed_hit(zone, enemy, ally, 1, 100_000)
      assert player(zone, ally).health == 0
    end
  end

  defp actors do
    {zone, _world} = start_zone()
    healer = enter_player(zone, @healer_id, class: 7, level: 50, position: @origin, yaw: @yaw)

    ally =
      enter_player(zone, @healer_id + 1,
        class: 4,
        level: 50,
        position: ahead(@origin, @yaw, 8.0)
      )

    {zone, healer, ally, passive_attacker(zone)}
  end

  defp auras(zone, guid), do: Map.values(zone_state(zone).player_info[guid][:auras] || %{})

  defp absorb_left(zone, guid) do
    PlayerResources.absorb_left(
      zone_state(zone).player_info[guid],
      System.monotonic_time(:millisecond)
    )
  end

  defp landed_damage(zone, enemy, ally, school) do
    # The real spell also grants a separate absorb. Count its expenditure, so
    # absorbing an already reduced hit cannot be mistaken for mitigation.
    absorb_before = absorb_left(zone, ally)
    {health, shield} = fixed_hit(zone, enemy, ally, school, 250)
    health + shield + absorb_before - absorb_left(zone, ally)
  end

  defp assert_saved_heal(ally, row, deadline) do
    remaining = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {:sent, @healer_id, :server_spell_go, payload} ->
        unless saved_heal?(payload, ally, row), do: assert_saved_heal(ally, row, deadline)
    after
      remaining ->
        flunk("the triggered heal did not land on the saved player during the hold")
    end
  end

  defp saved_heal?(payload, ally, row) do
    Enum.any?(SpellPacketDecode.go(payload).targets, fn
      %{unit_id: ^ally, effects: effects} ->
        Enum.any?(
          effects,
          &match?(%{spell4_effect_id: ^row, damage: %{adjusted_damage: heal}} when heal > 0, &1)
        )

      _ ->
        false
    end)
  end
end
