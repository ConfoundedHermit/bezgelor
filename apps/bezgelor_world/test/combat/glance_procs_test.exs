defmodule BezgelorWorld.Combat.GlanceProcsTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.{DamageCalculator, Unit}
  alias BezgelorWorld.Zone.Instance

  @position {1000.0, 10.0, 1000.0}
  @yeti_swing 3_941
  @yeti_damage_effect 42_521

  setup do
    Application.put_env(:bezgelor_world, :innate_passives, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, false) end)
    {zone, world} = start_zone()
    {:ok, zone: zone, world: world}
  end

  for {name, character, class, listener_id, base, readiness} <- [
        {"Atomic Spear", 1_919, 1, 119_202, 18_360, 50_150},
        {"Feedback", 2_919, 2, 178_862, 26_059, 70_459}
      ] do
    test "a Glance readies slotted #{name} on the defender", %{zone: zone, world: world} do
      character = unquote(character)
      class = unquote(class)
      listener_id = unquote(listener_id)
      base = unquote(base)
      readiness = unquote(readiness)

      Persistence.reset(character)
      defender = enter_player(zone, character, class: class, level: 50)
      attacker = spawn_creature(world, ahead(@position, 0.0, 2.0), level: 50)
      :ok = Instance.update_creature(zone, attacker, &Map.put(&1, :auto_attack, false))

      listener = fn -> find_aura(zone, defender, &(&1.effect_id == listener_id)) end
      assert %{proc: %{fired: 0}} = eventually(listener)

      set_bar(zone, defender, [])
      refute base in zone_state(zone).player_info[defender].spells.action_set
      land_hit(zone, attacker, defender, 1.0)
      assert %{proc: %{fired: 0}} = listener.()

      set_bar(zone, defender, [base])
      assert base in zone_state(zone).player_info[defender].spells.action_set
      land_hit(zone, attacker, defender, 0.0)
      assert %{proc: %{fired: 0}} = listener.()

      land_hit(zone, attacker, defender, 1.0)
      assert %{proc: %{fired: 1}} = listener.()

      assert %{caster_guid: ^defender, duration: 5_000} =
               eventually(fn -> find_aura(zone, defender, &(&1.spell4_id == readiness)) end)

      refute Enum.any?(
               Map.values(Map.get(creature(zone, attacker), :auras, %{})),
               &(&1.spell4_id == readiness)
             )
    end
  end

  defp find_aura(zone, player, match?) do
    auras = zone_state(zone).player_info[player][:auras] || %{}
    Enum.find(Map.values(auras), match?)
  end

  defp set_bar({world, instance}, player, actions) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      put_in(state.player_info[player].spells.action_set, actions)
    end)
  end

  defp land_hit({world, instance} = zone, attacker, defender, glance_chance) do
    caster = Unit.from_creature(creature(zone, attacker))
    effect = Enum.find(Store.get_spell4_effects(@yeti_swing), &(&1.id == @yeti_damage_effect))

    # Use the real roll and impact path without waiting on an NPC swing, variance or regeneration.
    victim = %{
      guid: defender,
      type: :player,
      level: 50,
      properties: %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => glance_chance, 61 => 0.0, 195 => 0.3}
    }

    random = fn
      95, 103 -> 100
      _min, max -> max
    end

    assert {:hit, roll} =
             DamageCalculator.calculate(caster, victim, effect,
               random: random,
               defer_hit: true,
               defer_shield: true
             )

    assert roll.glance_amount > 0 == glance_chance > 0

    hit = %{
      roll: roll,
      caster: caster,
      effect: effect,
      spell4: %{id: @yeti_swing},
      source: %{spell4_id: @yeti_swing, root_spell4_id: 0},
      pvp_factor: 1.0,
      announce_cast_id: nil
    }

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      {:noreply, after_hit} =
        Instance.handle_info(
          {:creature_spell_impact, attacker, defender, [{:resolve_hit, defender, hit}], nil},
          state
        )

      assert after_hit.entities[defender].health < state.entities[defender].health
      after_hit
    end)
  end
end
