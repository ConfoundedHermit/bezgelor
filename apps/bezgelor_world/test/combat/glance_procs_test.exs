defmodule BezgelorWorld.Combat.GlanceProcsTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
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
    test "a Glance lets the defender cast slotted #{name} only while ready", %{
      zone: {world, instance} = zone
    } do
      character = unquote(character)
      class = unquote(class)
      listener_id = unquote(listener_id)
      base = unquote(base)
      readiness = unquote(readiness)
      assert {:ok, %{id: spell}} = Store.get_spell4_for_tier(base, 1)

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

      cast(zone, defender, base, attacker, 1)
      assert_refused(character, 1, spell)

      land_hit(zone, attacker, defender, 1.0)
      assert %{proc: %{fired: 1}} = listener.()

      assert %{caster_guid: ^defender, duration: 5_000} =
               eventually(fn -> find_aura(zone, defender, &(&1.spell4_id == readiness)) end)

      refute Enum.any?(
               Map.values(Map.get(creature(zone, attacker), :auras, %{})),
               &(&1.spell4_id == readiness)
             )

      # Age the aura in a copy of the zone state so cleanup cannot run before this press.
      :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
        {key, _aura} =
          Enum.find(state.player_info[defender].auras, fn {_key, aura} ->
            aura.spell4_id == readiness
          end)

        expired = System.monotonic_time(:millisecond) - 1
        aged = put_in(state.player_info[defender].auras[key].expires_at, expired)
        request = %{spell4_base_id: base, target_id: attacker, client_cast_id: 2}
        {:noreply, after_press} = Instance.handle_cast({:cast_spell, defender, request}, aged)
        assert %{spell4_id: ^readiness} = after_press.player_info[defender].auras[key]
        assert after_press.player_info[defender].caster == state.player_info[defender].caster
        state
      end)

      assert_refused(character, 2, spell)

      flush_sent()
      cast(zone, defender, base, attacker, 3)
      assert_receive {:sent, ^character, :server_spell_start, payload}, 1_000
      assert {:ok, _cast_id, reader} = PacketReader.read_uint32(PacketReader.new(payload))
      assert {:ok, ^spell, _reader} = PacketReader.read_bits(reader, 18)

      if base == 18_360 do
        eventually(
          fn -> is_nil(find_aura(zone, defender, &(&1.spell4_id == readiness))) end,
          1_000
        )
      end
    end
  end

  defp assert_refused(character, cast_id, spell) do
    assert_receive {:sent, ^character, :server_spell_cast_result, payload}, 1_000
    assert {:ok, ^cast_id, reader} = PacketReader.read_uint32(PacketReader.new(payload))
    assert {:ok, ^spell, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, 0x97, _reader} = PacketReader.read_bits(reader, 9)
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
