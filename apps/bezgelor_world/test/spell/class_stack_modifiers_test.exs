defmodule BezgelorWorld.Spell.ClassStackModifiersTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellBuffsUpdate
  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster}
  alias BezgelorWorld.Zone.{Instance, PlayerAuras, PlayerResources}

  @player_id 13_201
  @electrocute_tier_four 55_649
  @high_voltage 70_409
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
