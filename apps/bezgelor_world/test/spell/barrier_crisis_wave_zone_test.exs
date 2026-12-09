defmodule BezgelorWorld.Spell.BarrierCrisisWaveZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Loadout, Persistence}
  alias BezgelorWorld.Zone.Instance

  @character_id 77_392
  @barrier 53_946
  @barrier_tier4 78_101
  @crisis_wave 25_579
  @crisis_wave_spell 41_382
  @barrier_bonus 87_437
  @barrier_effect 228_563
  @actuators 6
  @focus 15

  setup do
    {zone, _} = start_zone()

    base = %{ActionSets.empty_set() | slots: %{0 => @barrier, 1 => @crisis_wave}}

    :ok =
      Persistence.save(@character_id, %{ActionSets.new_state() | sets: %{0 => base, 1 => base}})

    on_exit(fn -> Persistence.reset(@character_id) end)

    guid = enter_player(zone, @character_id, class: 4, level: 50)
    {:ok, zone: zone, guid: guid}
  end

  test "the Tier 4 cast waives only Actuators for one instant Crisis Wave", %{
    zone: zone,
    guid: guid
  } do
    ready(zone, guid, 2, 400)
    assert press(zone, guid, @barrier, 1)
    assert eventually(fn -> info(zone, guid).vitals[@focus] == 300 end)
    refute bonus(info(zone, guid))

    assert_normal_crisis_wave(zone, guid, 2)

    buy_tier4(zone, guid)
    grant_bonus(zone, guid)

    # Actuators are waived, not Focus, and a refused cast does not consume the bonus.
    ready(zone, guid, 0, 151)
    refute press(zone, guid, @crisis_wave, 10)
    assert_refused(10, 0xA7)
    assert bonus(info(zone, guid))

    :sys.replace_state(via(zone), fn state ->
      put_in(state.entities[guid].health, 1)
    end)

    assert {%{steps: [%{at: 0}], costs: [%{vital: @focus, amount: 152}]}, vitals} =
             press_and_execute(zone, guid, 11, 0)

    assert vitals[@focus] == 0
    assert vitals[@actuators] == 0

    assert eventually(fn -> is_nil(bonus(info(zone, guid))) and player(zone, guid).health > 1 end)

    # The same upgraded loadout has no waiver left.
    ready(zone, guid, 0, 152)
    refute press(zone, guid, @crisis_wave, 12)
    assert_refused(12, 0x33)

    assert_normal_crisis_wave(zone, guid, 13)

    :ok = Instance.spec_request(zone, guid, {:set_spec, 1})
    assert Loadout.tier(info(zone, guid).spec, @barrier) == 1

    ready(zone, guid, 2, 400)
    assert press(zone, guid, @barrier, 14)
    assert eventually(fn -> info(zone, guid).vitals[@focus] == 300 end)
    refute bonus(info(zone, guid))

    assert_normal_crisis_wave(zone, guid, 15)
  end

  test "an expired helper still in storage cannot waive Actuators", %{zone: zone, guid: guid} do
    buy_tier4(zone, guid)
    grant_bonus(zone, guid)
    ready(zone, guid, 0, 152)

    request = %{spell4_base_id: @crisis_wave, client_cast_id: 20}

    state =
      :sys.replace_state(via(zone), fn state ->
        expires_at = System.monotonic_time(:millisecond) - 1

        state =
          update_in(state.player_info[guid].auras, fn auras ->
            Map.new(auras, fn
              {id, %{spell4_id: @barrier_bonus} = aura} -> {id, %{aura | expires_at: expires_at}}
              entry -> entry
            end)
          end)

        {:noreply, state} = Instance.handle_cast({:cast_spell, guid, request}, state)
        state
      end)

    assert bonus(state.player_info[guid])
    assert_refused(20, 0x33)
    assert state.player_info[guid].vitals[@focus] == 152
  end

  defp buy_tier4(zone, guid) do
    :ok =
      Instance.spec_request(
        zone,
        guid,
        {:changes,
         %ClientRequestActionSetChanges{
           action_set_index: 0,
           actions: [@barrier, @crisis_wave],
           action_tiers: [{@barrier, 5}],
           amps: []
         }}
      )

    assert Loadout.tier(info(zone, guid).spec, @barrier) == 5
  end

  defp grant_bonus(zone, guid) do
    ready(zone, guid, 2, 400)
    assert %{spell4: %{id: @barrier_tier4}} = press(zone, guid, @barrier, 9)

    assert %{effect_id: @barrier_effect, duration: 5_000, caster_guid: ^guid} =
             eventually(fn -> bonus(info(zone, guid)) end)
  end

  defp assert_normal_crisis_wave(zone, guid, n) do
    assert {%{
              steps: [%{at: 1_250}],
              costs: [%{vital: 18, amount: 2}, %{vital: @focus, amount: 152}]
            }, vitals} = press_and_execute(zone, guid, n, 2)

    assert vitals[@focus] == 0
    assert vitals[@actuators] == 0
  end

  defp assert_refused(n, result) do
    assert_receive {:sent, @character_id, :server_spell_cast_result, payload}, 1_000
    assert {:ok, ^n, reader} = PacketReader.read_uint32(PacketReader.new(payload))
    assert {:ok, @crisis_wave_spell, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, ^result, _reader} = PacketReader.read_bits(reader, 9)
  end

  # An atomic snapshot of admission keeps the check deterministic for zero-delay casts.
  defp press(zone, guid, base, n) do
    request = %{spell4_base_id: base, client_cast_id: n}

    state =
      :sys.replace_state(via(zone), fn state ->
        {:noreply, state} = Instance.handle_cast({:cast_spell, guid, request}, state)
        state
      end)

    state.player_info[guid].caster.pending
    |> Map.values()
    |> Enum.find(&(&1.client_cast_id == n))
  end

  # Capture the real schedule, then run its execute event atomically to isolate the
  # debits from the Medic's out-of-combat Actuator regeneration.
  defp press_and_execute(zone, guid, n, actuators) do
    request = %{spell4_base_id: @crisis_wave, client_cast_id: n}
    caller = self()
    ref = make_ref()

    :sys.replace_state(via(zone), fn state ->
      {:noreply, state} =
        Instance.handle_cast(
          {:cast_spell, guid, request},
          ready_state(state, guid, actuators, 152)
        )

      case Enum.find(state.player_info[guid].caster.pending, fn {_id, cast} ->
             cast.client_cast_id == n
           end) do
        {id, cast} ->
          {:noreply, state} = Instance.handle_info({:spell_execute, guid, id}, state)
          send(caller, {ref, {cast, state.player_info[guid].vitals}})
          state

        nil ->
          send(caller, {ref, nil})
          state
      end
    end)

    assert_receive {^ref, result}
    result
  end

  # Reset cooldowns to exercise repeated casts without waiting sixty seconds.
  defp ready(zone, guid, actuators, focus) do
    :sys.replace_state(via(zone), &ready_state(&1, guid, actuators, focus))
  end

  defp ready_state(state, guid, actuators, focus) do
    state
    |> put_in([:player_info, guid, :vitals, @actuators], actuators)
    |> put_in([:player_info, guid, :vitals, @focus], focus)
    |> update_in([:player_info, guid, :properties], &Map.merge(&1, %{107 => 0.0, 108 => 0.0}))
    |> update_in([:player_info, guid, :caster], fn caster ->
      %{caster | cooldowns: %{}, shared_cooldowns: %{}, global_cooldowns: %{}}
    end)
  end

  defp bonus(info) do
    info |> Map.get(:auras, %{}) |> Map.values() |> Enum.find(&(&1.effect_id == @barrier_effect))
  end

  defp info(zone, guid), do: zone_state(zone).player_info[guid]
  defp via({world, instance}), do: Instance.via_tuple(world, instance)
end
