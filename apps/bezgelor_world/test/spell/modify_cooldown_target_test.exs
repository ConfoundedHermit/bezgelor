defmodule BezgelorWorld.Spell.ModifyCooldownTargetTest do
  @moduledoc """
  ModifySpellCooldown rows aimed at another unit (34 of 522: targetFlags 2 or 4) did nothing; only
  the caster's own rows ran. The client's apply walks the cooldowns of the unit the effect lands on
  (Spell.CooldownModifier), so the target's change: the Spellslinger's Affinity heal (79107, "Proc
  - Heal") takes 1 s off the healed ally's spells of group 8, and a player's client is told the new
  time.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster

  @affinity 79_107
  # Wild Barrage, a spell of group 8.
  @wild_barrage 48_905

  defp player(guid), do: %{guid: guid, type: :player, entity_type: 20, health: 100, max_health: 100, faction: 166, alive?: true}

  test "Affinity's row lands on the healed ally as a change of that ally's cooldowns" do
    {:ok, spell4} = Store.get(:spells, @affinity)
    caster = player(1)
    ally = player(2)
    targets = [%{flags: 1, unit: caster, effects: []}, %{flags: 2, unit: ally, effects: []}]

    {_targets, actions, _} =
      @affinity
      |> Store.get_spell4_effects()
      |> Enum.filter(&(Map.get(&1, :effectType) == 0x49))
      |> Enum.reduce({targets, [], []}, &Caster.run_effect(&1, spell4, caster, &2, %{effect_id: fn -> 1 end}, %{}))

    assert [{:modify_cooldown_of, 2, 2, 8, 2, value}] = actions
    assert value == -1000.0
  end

  test "lasting rows aimed at another unit still update that unit's cooldowns" do
    jetpack_action_bar = 85_428
    {:ok, spell4} = Store.get(:spells, jetpack_action_bar)
    caster = player(1)
    ally = player(2)
    targets = [%{flags: 1, unit: caster, effects: []}, %{flags: 2, unit: ally, effects: []}]

    {_targets, actions, _} =
      jetpack_action_bar
      |> Store.get_spell4_effects()
      |> Enum.filter(&(Map.get(&1, :effectType) == 0x49))
      |> Enum.reduce({targets, [], []}, &Caster.run_effect(&1, spell4, caster, &2, %{effect_id: fn -> 1 end}, %{}))

    assert Enum.sort(actions) == [
             {:modify_cooldown_of, 2, 1, 85_427, 3, 2500.0},
             {:modify_cooldown_of, 2, 1, 85_431, 3, 2500.0}
           ]
  end

  test "the ally's running cooldown of a group 8 spell is 1 s shorter, and its client is told" do
    assert 8 in Store.get_spell4_groups(@wild_barrage)
    now = 100_000
    ally = %{Caster.new() | cooldowns: %{@wild_barrage => now + 5_000, 1 => now + 5_000}}

    {ally, packets} = Caster.modify_cooldown(ally, {2, 8, 2, -1000.0}, now)
    assert ally.cooldowns[@wild_barrage] == now + 4_000
    # Not in group 8: unchanged.
    assert ally.cooldowns[1] == now + 5_000
    assert [{:to_caster, :server_spell_cooldown_start, _}] = packets
  end
end
