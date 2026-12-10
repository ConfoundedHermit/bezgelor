defmodule BezgelorWorld.Zone.AuraMaxShieldTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Ability.Loadout
  alias BezgelorWorld.Zone.PlayerResources

  @shield_surge 16_757
  # The base ability is index 1. Eight upgrades select Spell4 60297 at index 9.
  @shield_surge_tier 9
  @shield_surge_capacity 60_330
  @base_shield 100
  @raised_shield 150
  @starter_shield %{item_id: 8_534, slot: 15}
  @starter_shield_cap 450

  test "a normal Tier 8 Shield Surge cast fills the raised cap, then expiry clamps it" do
    {zone, guid, via} = enter_medic(nil)
    equip_shield_surge(via, guid)
    assert PlayerResources.shield(info(via, guid)) == @base_shield

    Instance.cast_spell(zone, guid, %{
      spell4_base_id: @shield_surge,
      target_id: guid,
      client_cast_id: 1,
      confirm_cast: true
    })

    assert_shield_cap_packet(guid, @raised_shield, 3_000)

    assert_shield_heal_log(guid, @raised_shield - @base_shield)
    assert_shield_stat_packet(guid, @raised_shield)
    assert PlayerResources.shield_max(info(via, guid)) == @raised_shield
    assert info(via, guid).shield == @raised_shield

    assert_shield_cap_packet(guid, @base_shield, 7_500)
    assert_shield_stat_packet(guid, @base_shield)
    assert PlayerResources.shield_max(info(via, guid)) == @base_shield
    assert info(via, guid).shield == @base_shield
  end

  test "the capacity aura does not fill the raised cap, but regeneration can" do
    {zone, guid, via} = enter_medic(nil)
    cast_child(zone, guid, @shield_surge_capacity)
    assert_shield_cap_packet(guid, @raised_shield, 3_000)
    raised = info(via, guid)
    assert PlayerResources.shield_max(raised) == @raised_shield
    assert PlayerResources.shield(raised) == @base_shield

    # Check regeneration at the end of the reboot delay without advancing the zone clock.
    {regenerated, [_]} =
      PlayerResources.regen_shield(raised, guid, raised.shield_hit_at + 60_000, 2_000)

    assert regenerated.shield == @raised_shield
  end

  test "raising the cap does not recover shield left over from a larger equipment cap" do
    {zone, guid, via} = enter_medic(200)
    assert PlayerResources.shield(info(via, guid)) == @base_shield

    cast_child(zone, guid, @shield_surge_capacity)
    assert_shield_cap_packet(guid, @raised_shield, 3_000)
    assert info(via, guid).shield == @base_shield
  end

  test "the combat shield cap preserves float32 rounding and character-level scaling" do
    {_zone, guid, via} = enter_medic(200)

    aura = %{
      spell4_id: @shield_surge_capacity,
      cast_key: {guid, 1},
      modifier: %{property: 41, priority: 0, percentage: 0.0, flat: 0.0, per_level: 1.0}
    }

    state =
      :sys.get_state(via)
      |> put_in([:player_info, guid, :auras], %{1 => aura})
      |> put_in([:player_info, guid, :properties, 41], 49.999999)
      |> update_in([Access.key(:entities), guid], &%{&1 | level: 50})

    assert %{shield: 100, max_shield: 100} = Instance.spell_world(state).unit.(guid)

    state = update_in(state.entities[guid], &%{&1 | level: 40})
    unit = Instance.spell_world(state).unit.(guid)
    assert_in_delta unit.properties[41], 90.0, 0.00001
    assert %{shield: 100, max_shield: 100} = unit
  end

  test "unequipping a shield clamps it before a re-equip can recover the old amount" do
    {world, instance} = zone = start_zone()
    guid = enter(zone, connection(), character: [class: 4, level: 50, equipped: []])
    via = Instance.via_tuple(world, instance)
    assert_equipped_shield_cap(guid, 0)

    # An equipment refresh reloads the item's reboot time. Keep regeneration out of the swap.
    reboot_at = System.monotonic_time(:millisecond) + 60_000
    :sys.replace_state(via, &put_in(&1, [:player_info, guid, :shield_hit_at], reboot_at))

    refresh_shield_gear(zone, via, guid, [@starter_shield])
    assert_equipped_shield_cap(guid, @starter_shield_cap)
    assert PlayerResources.shield_values(info(via, guid)) == {@starter_shield_cap, @starter_shield_cap}
    assert is_nil(Map.get(info(via, guid), :shield))

    refresh_shield_gear(zone, via, guid, [])
    assert_equipped_shield_cap(guid, 0)
    assert_shield_stat_packet(guid, 0)
    assert info(via, guid).shield == 0

    refresh_shield_gear(zone, via, guid, [@starter_shield])
    assert_equipped_shield_cap(guid, @starter_shield_cap)
    assert PlayerResources.shield_values(info(via, guid)) == {0, @starter_shield_cap}

    {_, opcode, cleared} = PlayerResources.shield_stat(guid, 0)
    refute_received {:sent, ^opcode, ^cleared, _}
  end

  defp refresh_shield_gear(zone, via, guid, items) do
    :sys.replace_state(via, &put_in(&1.player_info[guid].character.equipped, items))
    Instance.refresh_equipment(zone, guid)
  end

  defp enter_medic(stored_shield) do
    {world, instance} = zone = start_zone()
    guid = enter(zone, connection(), character: [class: 4, level: 50])
    via = Instance.via_tuple(world, instance)

    # Block passive regeneration: only HealShields should fill the extra capacity.
    :sys.replace_state(via, fn state ->
      state
      |> put_in([:player_info, guid, :properties, 41], @base_shield / 1)
      |> put_in([:player_info, guid, :properties, 178], 60_000.0)
      |> put_in([:player_info, guid, :shield], stored_shield)
      |> put_in([:player_info, guid, :shield_hit_at], System.monotonic_time(:millisecond))
    end)

    {zone, guid, via}
  end

  defp equip_shield_surge(via, guid) do
    :sys.replace_state(via, fn state ->
      %{spec: spec} = state.player_info[guid]

      set = %{
        Loadout.active_set(spec)
        | slots: %{0 => @shield_surge},
          tiers: %{@shield_surge => @shield_surge_tier}
      }

      state
      |> put_in([:player_info, guid, :spec, :sets, spec.active], set)
      |> put_in([:player_info, guid, :spells, :action_set], [@shield_surge])
    end)
  end

  defp info(via, guid), do: :sys.get_state(via).player_info[guid]

  defp cast_child(zone, guid, spell4_id) do
    Instance.cast_spell(zone, guid, %{
      spell4_id: spell4_id,
      target_id: guid,
      user_initiated: false
    })
  end

  defp assert_shield_cap_packet(guid, cap, timeout) do
    base = @base_shield / 1
    cap = cap / 1

    assert_receive {:sent, :server_entity_properties_update,
                    <<^guid::little-32, 1, 41, ^base::little-float-32, ^cap::little-float-32>>,
                    :ok},
                   timeout
  end

  defp assert_equipped_shield_cap(guid, cap) do
    {_, stat_opcode, shield} = PlayerResources.shield_stat(guid, cap)

    assert_receive {:sent, opcode, <<^guid::little-32, count, entries::binary>> = payload, :ok}
                   when (opcode == :server_entity_properties_update and count > 1) or
                          (opcode == stat_opcode and payload == shield),
                   3_000

    assert opcode == :server_entity_properties_update, "current shield sent before equipment capacity"
    assert [cap / 1] == for(<<id, _::little-float-32, value::little-float-32 <- entries>>, id == 41, do: value)
  end

  defp assert_shield_heal_log(guid, amount) do
    assert_receive {:sent, :server_combat_log, <<_::2, 12::6, _::binary>> = bytes, :ok}, 3_000

    reader = PacketReader.new(bytes)
    {:ok, 12, reader} = PacketReader.read_bits(reader, 6)
    {:ok, ^amount, reader} = PacketReader.read_uint32(reader)
    {:ok, _overheal, reader} = PacketReader.read_uint32(reader)
    {:ok, 0, reader} = PacketReader.read_uint32(reader)
    {:ok, 118, reader} = PacketReader.read_bits(reader, 8)
    {:ok, ^guid, reader} = PacketReader.read_uint32(reader)
    {:ok, ^guid, reader} = PacketReader.read_uint32(reader)
    assert {:ok, 60_329, _reader} = PacketReader.read_bits(reader, 18)
  end

  defp assert_shield_stat_packet(
         guid,
         expected,
         deadline \\ System.monotonic_time(:millisecond) + 3_000
       ) do
    remaining = max(deadline - System.monotonic_time(:millisecond), 0)

    assert_receive {:sent, :server_entity_stat_update_integer,
                    <<^guid::little-32, _::binary>> = bytes, verdict},
                   remaining,
                   "no shield stat #{expected} for unit #{guid}"

    reader = PacketReader.new(bytes)
    {:ok, ^guid, reader} = PacketReader.read_uint32(reader)
    {:ok, stat, reader} = PacketReader.read_bits(reader, 5)
    {:ok, value, _reader} = PacketReader.read_uint32(reader)

    if {stat, value} == {20, expected},
      do: assert(verdict == :ok),
      else: assert_shield_stat_packet(guid, expected, deadline)
  end
end
