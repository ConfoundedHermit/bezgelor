defmodule BezgelorWorld.Combat.DecimateDeflectTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Zone.Instance

  @character 19_699
  @position {1000.0, 10.0, 1000.0}
  @decimate_base 31_937
  @decimate_tier_nine 59_671
  @analyze_weakness 38_803
  @listener 179_699
  @reset 70_635
  @incoming_source %{spell4_id: 3_941, root_spell4_id: 0}
  @outgoing_source %{spell4_id: 38_765, root_spell4_id: 0}

  test "a slotted Decimate resets on its owner's deflect once every three seconds" do
    previous = Application.fetch_env(:bezgelor_world, :innate_passives)
    Application.put_env(:bezgelor_world, :innate_passives, true)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :innate_passives, value)
        :error -> Application.delete_env(:bezgelor_world, :innate_passives)
      end
    end)

    {zone, world} = start_zone()
    Persistence.reset(@character)
    stalker = enter_player(zone, @character, class: 5, level: 50)
    creature = spawn_creature(world, ahead(@position, 0.0, 2.0), level: 50)
    :ok = Instance.update_creature(zone, creature, &Map.put(&1, :auto_attack, false))

    set_bar(zone, stalker, [])

    assert %{caster_guid: ^stalker, proc: %{cooldown_ms: 3_000, fired: 0}} =
             eventually(fn -> aura(zone, stalker, &(&1.effect_id == @listener)) end)

    # Start with existing ranked cooldowns so the test isolates the reactive reset.
    set_cooldowns(zone, stalker)
    settle(zone, :creature_spell_impact, creature, stalker, :avoided, @incoming_source)
    assert on_cooldown?(zone, stalker, @decimate_tier_nine)
    assert %{proc: %{fired: 0}} = aura(zone, stalker, &(&1.effect_id == @listener))

    set_bar(zone, stalker, [@decimate_base])
    settle(zone, :spell_impact, stalker, creature, :avoided, @outgoing_source)
    settle(zone, :creature_spell_impact, creature, stalker, :glanced, @incoming_source)
    assert on_cooldown?(zone, stalker, @decimate_tier_nine)

    settle(zone, :creature_spell_impact, creature, stalker, :avoided, @incoming_source)
    eventually(fn -> not on_cooldown?(zone, stalker, @decimate_tier_nine) end)
    assert on_cooldown?(zone, stalker, @analyze_weakness)

    assert %{caster_guid: ^stalker, duration: 5_000} =
             aura(zone, stalker, &(&1.spell4_id == @reset))

    refute Enum.any?(
             Map.values(Map.get(creature(zone, creature), :auras, %{})),
             &(&1.spell4_id == @reset)
           )

    assert %{effect_unique_id: listener_key, proc: %{fired: 1, window_at: first}} =
             aura(zone, stalker, &(&1.effect_id == @listener))

    set_cooldowns(zone, stalker)
    settle(zone, :creature_spell_impact, creature, stalker, :avoided, @incoming_source)
    assert on_cooldown?(zone, stalker, @decimate_tier_nine)

    assert %{proc: %{fired: 1, window_at: ^first}} =
             aura(zone, stalker, &(&1.effect_id == @listener))

    # Expire the proc window without sleeping or reapplying the always-present listener.
    :sys.replace_state(via(zone), fn state ->
      put_in(state.player_info[stalker].auras[listener_key].proc.window_at, now() - 3_000)
    end)

    set_bar(zone, stalker, [])
    settle(zone, :creature_spell_impact, creature, stalker, :avoided, @incoming_source)
    assert on_cooldown?(zone, stalker, @decimate_tier_nine)

    set_bar(zone, stalker, [@decimate_base])
    settle(zone, :creature_spell_impact, creature, stalker, :avoided, @incoming_source)
    eventually(fn -> not on_cooldown?(zone, stalker, @decimate_tier_nine) end)
    assert on_cooldown?(zone, stalker, @analyze_weakness)

    assert %{effect_unique_id: ^listener_key, proc: %{fired: 1}} =
             aura(zone, stalker, &(&1.effect_id == @listener))
  end

  defp settle(zone, impact_kind, attacker, victim, event, source) do
    :sys.replace_state(via(zone), fn state ->
      # Feed in the settled combat result. The zone dispatch, proc checks,
      # child cast and cooldown mutation all run through their normal paths.
      {:noreply, settled} =
        Instance.handle_info(
          {impact_kind, attacker, victim, [{event, victim, attacker, source}], nil},
          state
        )

      settled
    end)
  end

  defp set_bar(zone, player, actions) do
    :sys.replace_state(via(zone), fn state ->
      put_in(state.player_info[player].spells.action_set, actions)
    end)
  end

  defp set_cooldowns(zone, player) do
    :sys.replace_state(via(zone), fn state ->
      until = now() + 60_000

      put_in(state.player_info[player].caster.cooldowns, %{
        @decimate_tier_nine => until,
        @analyze_weakness => until
      })
    end)
  end

  defp on_cooldown?(zone, player, spell),
    do: Map.has_key?(Instance.spell_state(zone, player).cooldowns, spell)

  defp aura(zone, player, match?) do
    auras = zone_state(zone).player_info[player][:auras] || %{}
    Enum.find(Map.values(auras), match?)
  end

  defp via({world, instance}), do: Instance.via_tuple(world, instance)
  defp now, do: System.monotonic_time(:millisecond)
end
