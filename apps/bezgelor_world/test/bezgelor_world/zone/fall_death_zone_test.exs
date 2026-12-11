defmodule BezgelorWorld.Zone.FallDeathZoneTest do
  @moduledoc """
  A fall's damage in a real zone instance goes through the same pipeline as any hit
  (`Instance.fall_landed/3`, which the detector of `Zone.FallDamage` calls on a landing): a
  lethal fall kills, DelayDeath holds it, a dead player does not die again, and the death's
  cause is recorded as falling.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase
  import Bezgelor.Events.TestHelpers

  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  setup do
    previous = Application.get_env(:bezgelor_world, :fall_damage)
    Application.put_env(:bezgelor_world, :fall_damage, :on)

    world_id = 951_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Fall"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)

      if previous,
        do: Application.put_env(:bezgelor_world, :fall_damage, previous),
        else: Application.delete_env(:bezgelor_world, :fall_damage)
    end)

    {:ok, zone: {world_id, 1}}
  end

  defp health(zone, guid), do: player(zone, guid).health

  # The zone sets a player's maximum health from its level and class; it enters at full health.
  defp full(zone, guid) do
    %{health: health, max_health: max} = player(zone, guid)
    assert health == max
    max
  end

  defp dead?(zone, guid) do
    {:ok, status} = Instance.death_admin(zone, guid, :status)
    status.dead?
  end

  defp put_aura(zone, guid, key, aura) do
    :sys.replace_state(Instance.via_tuple(elem(zone, 0), 1), fn state ->
      put_in(state.player_info[guid][:auras], Map.put(state.player_info[guid][:auras] || %{}, key, aura))
    end)
  end

  defp safe_fall(multiplier),
    do: %{modifier: %{property: 134, priority: 1, percentage: multiplier, flat: 0.0, per_level: 0.0}}

  test "a fall of 55 m or more measured kills a player at full health", %{zone: zone} do
    guid = enter_player(zone, 1, health: 1_000)
    Instance.fall_landed(zone, guid, 60.0)
    assert health(zone, guid) == 0
    assert dead?(zone, guid)
  end

  test "31 to 41 m drops (24 to 39 m measured) never kill at full health", %{zone: zone} do
    guid = enter_player(zone, 2, health: 1_000)
    max = full(zone, guid)
    # 24 m past the safe drop: 60 % of the maximum.
    Instance.fall_landed(zone, guid, 39.0)
    assert health(zone, guid) == max - trunc(max * 0.6)
    refute dead?(zone, guid)
  end

  test "Safe Fall's multiplier brings a 60 m fall under the health", %{zone: zone} do
    guid = enter_player(zone, 3, health: 1_000)
    max = full(zone, guid)
    put_aura(zone, guid, 57_783, safe_fall(0.4))
    Instance.fall_landed(zone, guid, 60.0)
    assert health(zone, guid) == max - trunc(max * 0.4)
    refute dead?(zone, guid)
  end

  test "an immunity takes nothing", %{zone: zone} do
    guid = enter_player(zone, 4, health: 1_000)
    max = full(zone, guid)
    put_aura(zone, guid, 63_134, %{modifier: %{property: 134, priority: 1, percentage: 0.0, flat: 0.0, per_level: 0.0}})
    Instance.fall_landed(zone, guid, 60.0)
    assert health(zone, guid) == max
  end

  test "a DelayDeath save holds a lethal fall as any fatal hit", %{zone: zone} do
    guid = enter_player(zone, 5, health: 1_000)

    put_aura(zone, guid, {1, 1}, %{
      delay_death: %{mode: 0, spell4_id: 0, hold_ms: 600, prerequisite: 0},
      caster_guid: guid,
      spell4_id: 1,
      cast_id: 1,
      cast_key: {guid, 1},
      effect_id: 1,
      effect_unique_id: System.unique_integer([:positive]),
      type: 0,
      duration: 0
    })

    Instance.fall_landed(zone, guid, 60.0)
    assert health(zone, guid) == 1
    refute dead?(zone, guid)
  end

  test "a dead player does not die again; the death's cause is falling", %{zone: zone} do
    subscribe([:combat_death, :combat_damage_taken])
    guid = enter_player(zone, 6, health: 1_000)
    max = full(zone, guid)

    Instance.fall_landed(zone, guid, 60.0)
    assert dead?(zone, guid)
    assert_receive {:event, :combat_damage_taken, %{amount: ^max, source_type: :falling}}, 1_000
    assert_receive {:event, :combat_death, %{killer_type: :falling}}, 1_000

    Instance.fall_landed(zone, guid, 60.0)
    assert dead?(zone, guid)
    refute_receive {:event, :combat_death, _}, 300
  end

  test "log and off modes take nothing", %{zone: zone} do
    guid = enter_player(zone, 7, health: 1_000)
    max = full(zone, guid)

    for mode <- [:log, :off] do
      Application.put_env(:bezgelor_world, :fall_damage, mode)
      Instance.fall_landed(zone, guid, 60.0)
      assert health(zone, guid) == max
      refute dead?(zone, guid)
    end
  end

  test "a fall that hurts fails a running Careful Descent (#1709), a harmless one does not", %{zone: zone} do
    guid = enter_player(zone, 4, health: 1_000)
    now = System.system_time(:millisecond)
    {c, _} = BezgelorWorld.Challenge.unlock(%BezgelorWorld.Challenge{}, 415, now)
    {c, _} = BezgelorWorld.Challenge.activate(c, 415, now, %{force: true})

    :sys.replace_state(Instance.via_tuple(elem(zone, 0), 1), fn state ->
      entry = %{challenges: c, character_id: nil, zones: nil}
      Map.put(state, :player_challenges, Map.put(Map.get(state, :player_challenges) || %{}, guid, entry))
    end)

    running? = fn ->
      state = :sys.get_state(Instance.via_tuple(elem(zone, 0), 1))
      BezgelorWorld.Challenge.active?(state.player_challenges[guid].challenges, 415)
    end

    # 15 m is the safe drop: no damage, the challenge runs on.
    Instance.fall_landed(zone, guid, 10.0)
    assert running?.()

    Instance.fall_landed(zone, guid, 39.0)
    refute running?.()
  end
end
