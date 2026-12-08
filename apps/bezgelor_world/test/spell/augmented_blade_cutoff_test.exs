defmodule BezgelorWorld.Spell.AugmentedBladeCutoffTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Auras, Prerequisite, Procs}
  alias BezgelorWorld.Zone.Instance

  @blade 30_896
  @blade_on 79_753
  @blade_off 57_357
  @kinetic_energy 6
  @rage 79_757
  @overdrive 42_908
  @overdrive_fixture_id 1_000_001

  test "the live toggle stays on at 250 energy and invokes its off spell below it" do
    {zone, player} = warrior_with_rage()

    edit_zone(zone, fn state ->
      # Both transitions happen before another scheduled drain can run.
      state = put_in(state.player_info[player].vitals[@kinetic_energy], 251)

      {:noreply, at_threshold} =
        Instance.handle_cast({:change_vital, player, @kinetic_energy, -1}, state)

      assert @blade_on in Auras.spell_ids(at_threshold.player_info[player].auras)
      refute pending_off?(at_threshold, player)

      {:noreply, below_threshold} =
        Instance.handle_cast({:change_vital, player, @kinetic_energy, -1}, at_threshold)

      below_threshold
    end)

    eventually(fn -> @blade_on not in spells(zone, player) end, 2_000)
    eventually(fn -> count(zone, player) == 0 end, 5_000)
  end

  test "Overdrive allows zero energy and the cutoff still runs when Overdrive expires at zero" do
    {zone, player} = warrior_with_rage()
    starting_count = count(zone, player)

    edit_zone(zone, fn state ->
      effect = %{
        effect_unique_id: @overdrive_fixture_id,
        spell4_id: @overdrive,
        caster_guid: player,
        cast_id: @overdrive_fixture_id,
        duration: 0
      }

      {auras, _} =
        Auras.add(state.player_info[player].auras, effect, System.monotonic_time(:millisecond))

      state = put_in(state.player_info[player].auras, auras)

      {:noreply, state} =
        Instance.handle_cast({:change_vital, player, @kinetic_energy, -1_000}, state)

      state
    end)

    eventually(fn -> count(zone, player) > starting_count end, 2_000)
    assert @blade_on in spells(zone, player)
    assert zone_state(zone).player_info[player].vitals[@kinetic_energy] == 0

    edit_zone(zone, fn state ->
      put_in(
        state.player_info[player].auras[@overdrive_fixture_id].expires_at,
        System.monotonic_time(:millisecond)
      )
    end)

    eventually(fn -> @blade_on not in spells(zone, player) end, 2_000)
    eventually(fn -> count(zone, player) == 0 end, 5_000)
  end

  test "the new event does not enable the separate Power Link cutoff" do
    {:ok, spell} = Store.get(:spells, 79_790)
    {:ok, effect} = Store.get(:spell4_effects, 210_455)
    unit = %{guid: 1, auras: [], vitals: %{@kinetic_energy => 249}}
    target = %{unit: unit, effects: []}

    assert {_, [{:apply_aura, 1, aura}], []} =
             AuraEffects.apply(effect, 1, target, 0, spell, unit, {[target], [], []})

    {auras, _} = Auras.add(%{}, aura, 0)

    assert Prerequisite.met?(aura.proc.target_condition, unit)
    refute Procs.watches_vital_changes?(auras)
    assert {^auras, [], []} = Procs.fire(auras, :vital_changed, 1, nil, 0, random: fn -> 0.0 end)
  end

  defp warrior_with_rage do
    {zone, _} = start_zone()
    player = enter_player(zone, 13_301, class: 1, level: 50)
    Instance.change_vital(zone, player, @kinetic_energy, 1_000)
    cast(zone, player, @blade)
    eventually(fn -> count(zone, player) >= 2 end, 5_000)
    {zone, player}
  end

  defp pending_off?(state, player) do
    Enum.any?(state.player_info[player].caster.pending, fn
      {_id, %{spell4: %{id: @blade_off}}} -> true
      _ -> false
    end)
  end

  defp edit_zone({world, instance}, fun),
    do: :sys.replace_state(Instance.via_tuple(world, instance), fun)

  defp auras(zone, guid), do: zone_state(zone).player_info[guid][:auras] || %{}
  defp spells(zone, guid), do: Auras.spell_ids(auras(zone, guid))
  defp count(zone, guid), do: Map.get(Auras.stack_counts(auras(zone, guid)), @rage, 0)
end
