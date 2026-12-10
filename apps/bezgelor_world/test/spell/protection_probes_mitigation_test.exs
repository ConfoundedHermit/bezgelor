defmodule BezgelorWorld.Spell.ProtectionProbesMitigationTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase
  import BezgelorWorld.DefensiveEffectsCase

  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Zone.Instance

  @medic_id 47_401
  @ally_id 47_402
  @protection_probes 25_613
  @protection_probes_buff 41_417
  @protection_probes_amp 708

  test "Protection Probes reduces all three damage schools on its caster and a party member until expiry" do
    {{world, instance} = zone, _} = start_zone()
    medic = enter_player(zone, @medic_id, class: 4, level: 30)
    ally = enter_player(zone, @ally_id, position: {1002.0, 10.0, 1000.0}, level: 30)
    Groups.sync()
    assert {:ok, group} = Groups.form_group([@medic_id, @ally_id], @medic_id)

    on_exit(fn ->
      Groups.leave_group(@ally_id, group)
      Groups.leave_group(@medic_id, group)
      Groups.sync()
    end)

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[medic].spells, fn spells ->
        %{spells | abilities: [@protection_probes], action_set: [@protection_probes]}
        |> Map.put(:amp_ids, [@protection_probes_amp])
      end)
    end)

    enemy = passive_attacker(zone)
    schools = [1, 2, 3]

    baseline =
      Map.new([medic, ally], fn target ->
        set_test_shield(zone, target)
        {target, Enum.map(schools, &fixed_hit(zone, enemy, target, &1))}
      end)

    cast(zone, medic, @protection_probes)

    for target <- [ally, medic] do
      eventually(
        fn ->
          auras = Map.get(zone_state(zone).player_info[target], :auras, %{})

          school_modifiers =
            for {_, %{spell4_id: @protection_probes_buff, caster_guid: ^medic} = aura} <- auras do
              assert aura.duration == 10_000
              aura.modifier.property
            end

          Enum.sort(school_modifiers) == [159, 160, 161]
        end,
        3_000,
        "Protection Probes did not deliver its mitigation child to #{target}"
      )

      set_test_shield(zone, target)

      for {school, {health, shield}} <- Enum.zip(schools, baseline[target]) do
        assert health > 0 and shield > 0
        reduced = round((health + shield) * 0.83)
        shielded = div(reduced, 2)
        assert fixed_hit(zone, enemy, target, school) == {reduced - shielded, shielded}
      end

      expire_spell_auras(zone, target, @protection_probes_buff)
      set_test_shield(zone, target)
      assert Enum.map(schools, &fixed_hit(zone, enemy, target, &1)) == baseline[target]
    end
  end
end
