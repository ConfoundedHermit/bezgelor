defmodule BezgelorWorld.Zone.PlayerAurasTest do
  @moduledoc """
  A player's auras, shields and resource decay as the zone keeps them
  (Zone.PlayerAuras, Zone.PlayerResources, Spell.Vital), with every packet
  checked by the client's parser.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.Spell.{PlayerProperties, Vital}
  alias BezgelorWorld.Zone.{PlayerAuras, PlayerResources}

  @guid 0x2000_0001

  defp info(class \\ 1, extra \\ %{}) do
    Map.merge(
      %{
        auras: %{},
        vitals: %{},
        properties: PlayerProperties.base(class, 6),
        character: %{class: class}
      },
      extra
    )
  end

  defp aura(spell4_id, id, extra \\ %{}) do
    Map.merge(
      %{
        effect_unique_id: id,
        effect_id: 1,
        spell4_id: spell4_id,
        type: 11,
        cc_state: nil,
        caster_guid: @guid,
        cast_id: id,
        duration: 5_000
      },
      extra
    )
  end

  defp check(outbound) do
    for {:to_all, opcode, bin} <- outbound,
        ClientOracle.available?(),
        do: assert({^opcode, :ok} = {opcode, ClientOracle.accepts?(opcode, bin)})
    outbound
  end

  test "an interrupt armor aura sends Stat 21; a CC hit spends it and sends it again" do
    {info, out, changes} = PlayerAuras.apply(info(), @guid, aura(76766, 1, %{interrupt_armor: 1}), 0)
    assert changes.interrupt_armor == 1
    assert [{:to_all, :server_entity_stat_update_integer, _}] = check(out)
    assert PlayerAuras.interrupt_armor(info) == 1

    {:blocked, info, out} = PlayerAuras.interrupt_armor_hit(info, @guid)
    check(out)
    assert PlayerAuras.interrupt_armor(info) == 0
    assert {:applies, _, []} = PlayerAuras.interrupt_armor_hit(info, @guid)
  end

  test "modifier auras report their properties; stealth reports entered and left" do
    modifier = %{property: 100, priority: 3, percentage: 1.2, flat: 0.0, per_level: 0.0}
    {info, _out, changes} = PlayerAuras.apply(info(), @guid, aura(1, 1, %{modifier: modifier}), 0)
    assert changes.properties == [100]

    {info, out, changes} = PlayerAuras.apply(info, @guid, aura(38784, 2, %{stealth: true, duration: 0}), 0)
    assert changes.stealth == :entered and PlayerAuras.stealthed?(info)
    # The client takes the state from ServerUnitStealth: unit id, then the bit (1: stealthed).
    assert {:to_all, :server_unit_stealth, <<unit::little-32, _::7, 1::1>>} = List.keyfind(out, :server_unit_stealth, 1)
    assert unit == @guid

    {info, out, changes} = PlayerAuras.remove(info, @guid, :stealth, :removed)
    assert changes.stealth == :left and not PlayerAuras.stealthed?(info)

    assert [{:to_all, :server_spell_buff_remove, _}, {:to_all, :server_unit_stealth, <<_::32, _::7, 0::1>>}] =
             check(out)
  end

  test "an ActionBarSet aura shows its bar to the holder and hides it when it ends" do
    # "c957 - charge retractor action bar" 44469: ActionBarShortcutSet 409 in the pet bar slot (1).
    {:ok, spell4} = BezgelorData.Store.get(:spells, 44_469)
    [effect] = BezgelorData.Store.get_spell4_effects(44_469)
    t = %{unit: %{guid: @guid}, effects: []}
    caster = %{guid: @guid}

    {_, [{:apply_aura, @guid, aura}], _} =
      BezgelorWorld.Spell.AuraEffects.apply(effect, 9, t, 0, spell4, caster, {[t], [], []})

    assert aura.action_bar == %{shortcut_set: 1, set_id: 409}

    {info, out, _} = PlayerAuras.apply(info(), @guid, Map.put(aura, :cast_id, 1), 0)
    assert [shown] = for({:to_player, :server_show_action_bar, bin} <- out, do: bin)

    # The bar's buttons cast through the set it shows (ClientGameCommand, `Zone.Instance.bar_button/3`).
    assert PlayerAuras.shown_bar(info, 1) == 409 and PlayerAuras.shown_bar(info, 0) == nil
    {info, out, _} = PlayerAuras.remove(info, @guid, {:spell4, 44_469}, :removed)
    assert [hidden] = for({:to_player, :server_show_action_bar, bin} <- out, do: bin)
    assert PlayerAuras.shown_bar(info, 1) == nil

    # With a bot out the pet bar slot goes back to the bot bar (299, naming the bot).
    bot = %{expires_at: nil, passive: false}

    {info, _, _} =
      PlayerAuras.apply(Map.put(info(), :pets, %{1 => bot}), @guid, Map.put(aura, :cast_id, 2), 0)

    {_info, out, _} = PlayerAuras.remove(info, @guid, {:spell4, 44_469}, :removed)
    assert [back] = for({:to_player, :server_show_action_bar, bin} <- out, do: bin)
    assert bits(back) == {1, 299, 1}

    # ShortcutSet (4 bits), ActionBarShortcutSetId (14 bits), the unit (32 bits); set 0 with
    # unit 0 hides it.
    assert bits(shown) == {1, 409, @guid} and bits(hidden) == {1, 0, 0}

    if ClientOracle.available?() do
      assert :ok = ClientOracle.accepts?(:server_show_action_bar, shown)
      assert :ok = ClientOracle.accepts?(:server_show_action_bar, hidden)
    end
  end

  defp bits(bin) do
    r = BezgelorProtocol.PacketReader.new(bin)
    {:ok, set, r} = BezgelorProtocol.PacketReader.read_bits(r, 4)
    {:ok, id, r} = BezgelorProtocol.PacketReader.read_bits(r, 14)
    {:ok, unit, _} = BezgelorProtocol.PacketReader.read_bits(r, 32)
    {set, id, unit}
  end

  test "an absorb aura's removal says the shield is gone" do
    {info, _, _} = PlayerAuras.apply(info(), @guid, aura(32823, 1, %{absorb: true}), 0)
    {_info, _out, changes} = PlayerAuras.expire(info, @guid, 5_000)
    assert changes.absorb_gone
  end

  test "a re-cast absorb replaces its aura without saying the shield is gone" do
    {info, _, _} = PlayerAuras.apply(info(), @guid, aura(32823, 1, %{absorb: true}), 0)
    {_info, _out, changes} = PlayerAuras.apply(info, @guid, aura(32823, 2, %{absorb: true}), 100)
    refute Map.get(changes, :absorb_gone)
  end

  test "persistence: Spell Surge's buff goes below 25 Spell Power" do
    {info, _, _} = PlayerAuras.apply(info(7), @guid, aura(47439, 1, %{duration: 0, persistence: [36425]}), 0)
    {kept, [], _} = PlayerAuras.check_persistence(info, @guid, %{vitals: %{9 => 80.0}, class: 7})
    assert map_size(kept.auras) == 1
    {gone, out, _} = PlayerAuras.check_persistence(info, @guid, %{vitals: %{9 => 10.0}, class: 7})
    assert gone.auras == %{}
    check(out)
  end

  describe "shields" do
    defp shielded do
      info(1, %{properties: Map.merge(PlayerProperties.base(1, 6), %{41 => 400.0})})
    end

    test "full on entry, hits take from it, it refills after the reboot time" do
      {info, out} = PlayerResources.enter(shielded(), @guid)
      assert PlayerResources.shield(info) == 400
      assert Enum.any?(check(out), &match?({:to_all, :server_entity_stat_update_integer, _}, &1))

      {info, out} = PlayerResources.consume_shield(info, @guid, 150, 1_000)
      check(out)
      assert PlayerResources.shield(info) == 250

      # 2.5 s reboot (ShieldRebootTime), then 25% of the maximum per 500 ms.
      assert {^info, []} = PlayerResources.regen_shield(info, @guid, 3_000, 250)
      {info, [_]} = PlayerResources.regen_shield(info, @guid, 3_500, 250)
      assert PlayerResources.shield(info) == 300
    end

    test "HealShields restores up to the maximum" do
      {info, _} = PlayerResources.enter(shielded(), @guid)
      {info, _} = PlayerResources.consume_shield(info, @guid, 100, 0)
      {info, [_]} = PlayerResources.heal_shield(info, @guid, 500)
      assert PlayerResources.shield(info) == 400
      assert {^info, []} = PlayerResources.heal_shield(info, @guid, 10)
    end
  end

  test "a Medic's Actuators start full and refill out of combat, not in it" do
    {info, out} = PlayerResources.enter(info(4), @guid)
    assert info.vitals[6] == 4.0
    assert Enum.any?(check(out), &match?({:to_all, :server_entity_stat_update_float, _}, &1))

    {info, out} = PlayerResources.modify_vital(info, @guid, 6, -4, 4)
    check(out)
    assert info.vitals[6] == 0.0

    assert {^info, []} = PlayerResources.regen(info, @guid, true, 1_500)
    {info, out} = PlayerResources.regen(info, @guid, false, 1_500)
    assert Enum.any?(check(out), &match?({:to_all, :server_entity_stat_update_float, _}, &1))
    assert info.vitals[6] == 1.0

    # A Warrior's Resource1 (Kinetic Energy) still starts empty and doesn't refill.
    {warrior, _} = PlayerResources.enter(info(1), @guid)
    refute Map.has_key?(warrior.vitals, 6)
    assert {^warrior, []} = PlayerResources.regen(warrior, @guid, false, 1_500)
  end

  test "a Power Charge stack is removed when its caster-persistence gate stops holding" do
    {info, _, _} =
      PlayerAuras.apply(info(4), @guid, aura(42_569, 1, %{duration: 0, persistence: [903]}), 0)

    fighting = %{in_combat?: true, vitals: %{6 => 1.0}, class: 4}
    calm = %{in_combat?: false, vitals: %{6 => 1.0}, class: 4}

    {kept, [], _} = PlayerAuras.check_persistence(info, @guid, fighting)
    assert map_size(kept.auras) == 1

    {gone, out, changes} = PlayerAuras.check_persistence(info, @guid, calm)
    assert gone.auras == %{}
    assert [{:to_all, :server_spell_buff_remove, _}] = check(out)
    assert [{:removed, %{spell4_id: 42_569}, :persistence}] = changes.events
  end

  test "builder resources drain out of combat after 3 s, not for Warriors or Medics" do
    props = PlayerProperties.base(2, 6)
    assert [] = Vital.decay(%{6 => 500.0}, props, 2, 2_000, 1_000)
    [{6, delta}] = Vital.decay(%{6 => 500.0}, props, 2, 3_000, 1_000)
    assert delta < 0
    assert [] = Vital.decay(%{6 => 500.0}, PlayerProperties.base(1, 6), 1, 10_000, 1_000)
    assert [] = Vital.decay(%{6 => 3.0}, PlayerProperties.base(4, 6), 4, 10_000, 1_000)
  end

  for {resource, class, loss} <- [{"Volatility", 2, 10.0}, {"Psi", 3, 0.5}] do
    test "#{resource} starts decaying 3 s after the later real gain or combat exit" do
      {info, _} = PlayerResources.enter(info(unquote(class)), @guid)
      cap = info.properties[10]
      info = %{info | vitals: Map.put(info.vitals, 6, cap)}

      for {events, due} <- [
            {%{entered_at: -20_000, resource_gained_at: -5_000}, -2_000},
            {%{entered_at: -20_000, left_combat_at: -5_000}, -2_000},
            {%{entered_at: -20_000, resource_gained_at: -5_000, left_combat_at: -9_000}, -2_000},
            {%{entered_at: -20_000, resource_gained_at: -9_000, left_combat_at: -5_000}, -2_000},
            {%{entered_at: -5_000}, -2_000},
            {%{entered_at: -20_000, resource_gained_at: 0}, 3_000}
          ] do
        info = Map.merge(info, events)
        assert {^info, []} = PlayerResources.regen(info, @guid, false, 1_000, due - 1)
        assert {^info, []} = PlayerResources.regen(info, @guid, true, 1_000, due)

        assert {%{vitals: %{6 => remaining}}, [{:to_all, :server_entity_stat_update_float, _}]} =
                 PlayerResources.regen(info, @guid, false, 1_000, due)

        assert remaining == cap - unquote(loss)
      end
    end
  end

  describe "Kinetic Energy drain" do
    # The last gain `ago` ms back; `regen` runs on the zone's clock.
    defp warrior(energy, ago, extra \\ %{}) do
      at = System.monotonic_time(:millisecond) - ago
      info(1, Map.merge(%{vitals: %{6 => energy}, kinetic_gain_at: at}, extra))
    end

    defp after_regen(info, in_combat?) do
      {info, _} = PlayerResources.regen(info, @guid, in_combat?, 1_000)
      info.vitals[6]
    end

    test "in combat and out of it, from 1.5 s after the last gain: 30 a tick below 800, 40 from 800" do
      assert after_regen(warrior(500.0, 1_000), true) == 500.0
      assert after_regen(warrior(500.0, 1_500), true) == 470.0
      assert after_regen(warrior(900.0, 1_500), false) == 860.0
    end

    test "not under Overdrive (42908), and the Energy Decay AMPs' property 117 scales it" do
      overdrive = %{auras: %{1 => aura(42_908, 1)}}
      assert after_regen(warrior(500.0, 5_000, overdrive), true) == 500.0

      slowed = warrior(500.0, 1_500)
      assert after_regen(%{slowed | properties: Map.put(slowed.properties, 117, 0.5)}, true) == 485.0
    end
  end
end
