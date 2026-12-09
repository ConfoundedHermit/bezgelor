defmodule BezgelorWorld.Combat.PersonalHealImpactTest do
  use ExUnit.Case

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{Auras, Caster, SupportEffects}
  alias BezgelorWorld.Test.SpellPacketDecode

  @healing_torrent 39_116
  @heal_row 85_067
  @sigil_tier_four 88_130
  @sigil_row 231_262
  @cast_id 45
  @severity 0.3
  @now 10_000

  test "an in-flight Healing Torrent reads the owner's Sigil mark, expiry and Multi-Heal at impact" do
    healer = %{unit(1) | properties: %{29 => 0.0, 112 => @severity, 154 => 1.0}}
    ally = %{unit(2) | health: 5_000}
    {marked, deadline} = put_sigil(healer, ally)

    # Start one missile before the mark exists, and the other before it expires.
    unmarked_launch = launch(healer, ally, @now - 1)
    marked_launch = launch(healer, marked, deadline - 1)

    assert {before, bonus} = settle(ally, unmarked_launch, @now)
    assert before > 0
    assert bonus == round(before * @severity)
    assert bonus > 0

    boosted = trunc(before * 1.1)
    boosted_bonus = round(boosted * @severity)
    assert settle(marked, unmarked_launch, @now) == {boosted, boosted_bonus}
    assert settle(marked, marked_launch, deadline - 1) == {boosted, boosted_bonus}
    assert settle(marked, marked_launch, deadline) == {before, bonus}
  end

  defp put_sigil(healer, ally) do
    assert {:ok, spell} = Store.get(:spells, @sigil_tier_four)
    assert {:ok, effect} = Store.get(:spell4_effects, @sigil_row)
    target = %{unit: ally, flags: 2, effects: []}
    world = %{effect_id: fn -> 1 end}

    assert {_, [{:apply_aura, _, aura}], []} =
             Caster.run_effect(effect, spell, healer, {[target], [], []}, world)

    {auras, _events} = Auras.add(Auras.new(), aura, @now)
    assert [%{expires_at: deadline} = mark] = Auras.personal_damage_modifiers(auras)
    assert deadline == @now + 3_000
    {Map.put(ally, :personal_damage_modifiers, [mark]), deadline}
  end

  defp launch(healer, target, at) do
    assert {:ok, spell} = Store.get(:spells, @healing_torrent)
    assert {:ok, effect} = Store.get(:spell4_effects, @heal_row)
    guid = target.guid

    assert {%{hit_result: _}, [{:resolve_health_heal, ^guid, heal}]} =
             SupportEffects.heal_target(effect, 1, target, spell, healer,
               announce_cast_id: @cast_id,
               defer_health_heal: true,
               multi_heal: true,
               crit: false,
               now: at,
               random: &fixed/2
             )

    heal
  end

  defp settle(target, pending, at) do
    guid = target.guid
    actions = Caster.resolve_health_heal(target, pending, at)

    assert [{:to_all, :server_spell_effect_result_announce, data} | _] = actions

    assert %{
             server_unique_id: @cast_id,
             spell4_effect_id: @heal_row,
             target_id: ^guid,
             results: [%{adjusted_damage: primary, overkill_amount: 0}]
           } = SpellPacketDecode.effect_result_announce(data)

    assert [bonus_log] = for({:to_all, :server_combat_log, log} <- actions, do: log)
    assert {:ok, 13, reader} = PacketReader.read_bits(PacketReader.new(bonus_log), 6)
    assert {:ok, bonus, reader} = PacketReader.read_uint32(reader)
    assert {:ok, 0, _} = PacketReader.read_uint32(reader)
    assert [^primary, ^bonus] = for({:heal, ^guid, amount} <- actions, do: amount)

    {primary, bonus}
  end

  defp unit(guid) do
    %{
      guid: guid,
      type: :player,
      class: 7,
      entity_type: 20,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      alive?: true,
      properties: %{}
    }
  end

  defp fixed(95, 103), do: 100
  defp fixed(1, 10_000), do: 1
end
