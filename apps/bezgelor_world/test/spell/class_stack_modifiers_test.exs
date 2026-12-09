defmodule BezgelorWorld.Spell.ClassStackModifiersTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellBuffsUpdate
  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.{Instance, PlayerAuras, PlayerResources}

  @player_id 13_201
  @electrocute_tier_four 55_649
  @high_voltage 70_409
  @unstable_anomaly_damage 56_175
  @unstable_anomaly_stack 75_033
  @tech_damage 142

  test "upgraded Electrocute builds High Voltage each pulse and restores Tech Damage at expiry" do
    {zone, world} = start_zone()
    position = {1000.0, 10.0, 1000.0}
    guid = enter_player(zone, @player_id, class: 2, level: 50, position: position)
    target = spawn_creature(world, ahead(position, 0.0, 5.0), health: 100_000)
    Instance.change_vital(zone, guid, 6, 100)

    info = zone_state(zone).player_info[guid]
    baseline = tech_damage(info)
    refute Map.has_key?(Auras.stack_counts(auras(info)), @high_voltage)
    flush_sent()

    cast(zone, guid, {:spell4, @electrocute_tier_four}, target)

    at_cap =
      eventually(
        fn ->
          info = zone_state(zone).player_info[guid]
          if Auras.stack_counts(auras(info))[@high_voltage] == 6, do: info
        end,
        6_000
      )

    assert [%{cast_id: cast_id, stacks: 6, expires_at: expires_at, applied_at: applied_at}] =
             Enum.filter(Map.values(auras(at_cap)), &(&1.spell4_id == @high_voltage))

    assert expires_at - applied_at == 5_000
    packet = stack_packet(guid, cast_id, 6)
    assert_receive {:sent, @player_id, :server_spell_buffs_update, ^packet}, 500
    assert_in_delta tech_damage(at_cap), baseline + 6 * 0.025, 0.000_001

    {still_active, _, _} = PlayerAuras.expire(at_cap, guid, expires_at - 1)
    assert Auras.stack_counts(auras(still_active))[@high_voltage] == 6

    {expired, _, _} = PlayerAuras.expire(at_cap, guid, expires_at)
    refute Map.has_key?(Auras.stack_counts(auras(expired)), @high_voltage)
    assert_in_delta tech_damage(expired), baseline, 0.000_001
  end

  test "Tier 8 Unstable Anomaly requests one High Voltage stack for each target hit" do
    {:ok, spell} = Store.get(:spells, @unstable_anomaly_damage)

    [damage, stack] =
      Enum.filter(Store.get_spell4_effects(spell.id), &(&1.id in [134_076, 228_832]))

    targets = [
      anomaly_target(2, 2, %{properties: %{101 => 1.0}}),
      anomaly_target(3, 4, %{}),
      anomaly_target(4, 4, %{effect_immunities: MapSet.new([8])}),
      anomaly_target(5, 4, %{invulnerable?: true}),
      anomaly_target(6, 4, %{absorb: 1_000})
    ]

    caster = anomaly_caster()
    world = %{random: &anomaly_roll/2}
    acc = Caster.run_effect(damage, spell, caster, {targets, [], []}, world)
    {_, actions, proxies} = Caster.run_effect(stack, spell, caster, acc, world)

    assert [{:damage, 3, dealt, _}, {:damage, 6, 0, _}] =
             Enum.filter(actions, &match?({:damage, _, _, _}, &1))

    assert dealt > 0
    assert [{:avoided, 2, 1, _}] = Enum.filter(actions, &match?({:avoided, _, _, _}, &1))

    assert Enum.map(proxies, &{&1.spell4_id, &1.target_id}) ==
             [{@unstable_anomaly_stack, 3}, {@unstable_anomaly_stack, 6}]

    {:ok, child} = Store.get(:spells, @unstable_anomaly_stack)
    {:ok, grant} = Store.get(:spell4_effects, 193_312)

    assert {_, [], [%{spell4_id: @high_voltage}]} =
             Caster.run_effect(
               grant,
               child,
               caster,
               {[%{flags: 1, unit: caster, effects: []}], [], []}
             )
  end

  test "Tier 8 Unstable Anomaly cannot request a stack from the ground fallback without a hit" do
    unit = anomaly_caster()
    world = %{units_near: fn _, _ -> [] end, unit: fn _ -> nil end}

    request = %{
      spell4_id: @unstable_anomaly_damage,
      ground_position: {106.0, 0.0, 100.0},
      user_initiated: false
    }

    {caster, actions} = Caster.cast(Caster.new(), request, unit, 1_000)

    assert [{:schedule, _, id}] = Enum.filter(actions, &match?({:schedule, _, _}, &1))
    {_caster, actions} = Caster.execute(caster, id, unit, 1_000, world)

    assert Enum.any?(actions, &match?({_, :server_spell_go, _}, &1))

    refute Enum.any?(actions, fn
             {_, :server_spell_start, packet} ->
               Decode.start(packet).spell4_id == @unstable_anomaly_stack

             {:delayed_cast, _, request} ->
               request.spell4_id == @unstable_anomaly_stack

             _ ->
               false
           end)
  end

  test "Try and Hurt Me only builds stacks within its Volatility window or in a suit" do
    {:ok, parent} = Store.get(:spells, 57_433)
    {:ok, row} = Store.get(:spell4_effects, 137_160)
    guid = 42
    holder = %{guid: guid, auras: [], vitals: %{6 => 50}}
    target = %{unit: holder, effects: []}

    assert {_, [{:apply_aura, ^guid, aura}], []} =
             AuraEffects.apply(row, 1, target, 0, parent, holder, {[target], [], []})

    assert %{tick_ms: 1_000} = aura.periodic

    for energy <- [29, 71] do
      assert Caster.periodic_tick(aura, %{holder | vitals: %{6 => energy}}) == []
    end

    for eligible <- [
          %{holder | vitals: %{6 => 30}},
          %{holder | vitals: %{6 => 70}},
          %{holder | auras: [47_860], vitals: %{6 => 0}},
          %{holder | auras: [51_513], vitals: %{6 => 100}}
        ] do
      assert [{:proxy_tick, ^guid, %{spell4_id: 57_434}}] = Caster.periodic_tick(aura, eligible)
    end
  end

  defp anomaly_caster do
    %{
      guid: 1,
      type: :player,
      class: 2,
      faction: 166,
      level: 10,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0}
    }
  end

  defp anomaly_target(guid, flags, attrs) do
    unit =
      Map.merge(
        %{
          guid: guid,
          type: :creature,
          entity_type: 0,
          alive?: true,
          faction: 171,
          level: 10,
          position: {105.0, 0.0, 100.0},
          health: 1_000,
          max_health: 1_000,
          shield: 0,
          max_shield: 0,
          properties: %{}
        },
        attrs
      )

    %{flags: flags, unit: unit, effects: []}
  end

  defp anomaly_roll(95, 103), do: 100
  defp anomaly_roll(low, _high), do: low

  defp auras(info), do: Map.get(info, :auras, %{})

  defp tech_damage(info) do
    Map.get_lazy(PlayerResources.effective_properties(info), @tech_damage, fn ->
      Store.unit_property_default(@tech_damage)
    end)
  end

  defp stack_packet(guid, cast_id, count) do
    {:ok, writer} =
      ServerSpellBuffsUpdate.write(
        %ServerSpellBuffsUpdate{
          buffs: [%{server_unique_id: cast_id, target_id: guid, count: count}]
        },
        PacketWriter.new()
      )

    PacketWriter.to_binary(writer)
  end
end
