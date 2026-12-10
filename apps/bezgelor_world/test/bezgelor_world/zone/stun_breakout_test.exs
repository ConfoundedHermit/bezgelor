defmodule BezgelorWorld.Zone.StunBreakoutTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, AuraPackets}
  alias BezgelorWorld.Zone.PlayerAuras

  @guid 0x2000_0001
  @stun %{
    effect_unique_id: 1,
    effect_id: 1,
    spell4_id: 76_100,
    type: 4,
    cc_state: 0,
    caster_guid: @guid,
    cast_id: 1,
    duration: 1_000
  }

  test "the victim receives its direction just before the CC state and can escape with short taps" do
    root = %{@stun | effect_unique_id: 2, effect_id: 2, cc_state: 11}
    {info, _, _} = PlayerAuras.apply(%{auras: %{}}, @guid, root, 0)

    {info, out, _} = PlayerAuras.apply(info, @guid, %{@stun | duration: 2_000}, 0)

    assert [
             {:to_player, :server_cc_state_stun_direction, <<direction>>},
             {:to_all, :server_entity_cc_state_set, _}
             | _
           ] = out

    assert direction in [1, 2, 4, 8]

    # Multiple input packets within one sample grant at most one credit.
    info =
      Enum.reduce(1..10, info, fn _, info ->
        PlayerAuras.stun_keys(info, direction, 0, 250)
      end)

    {info, [], %{}} = PlayerAuras.stun_tick(info, @guid, 250)
    assert info.stun_breakout.correct == 1

    # The tap was consumed. Silence lowers the threshold but grants no correct credit.
    {info, [], %{}} = PlayerAuras.stun_tick(info, @guid, 500)
    assert info.stun_breakout.correct == 1

    info =
      Enum.reduce([750, 1_000], info, fn now, info ->
        info = PlayerAuras.stun_keys(info, direction, 0, now)
        {info, [], %{}} = PlayerAuras.stun_tick(info, @guid, now)
        info
      end)

    info = PlayerAuras.stun_keys(info, direction, 0, 1_250)

    {info, out, %{events: [{:removed, %{cc_state: 0}, :broken}]}} =
      PlayerAuras.stun_tick(info, @guid, 1_250)

    assert {:to_all, :server_entity_cc_state_remove, _} =
             List.keyfind(out, :server_entity_cc_state_remove, 1)

    assert %{2 => %{cc_state: 11}} = info.auras
    refute Map.has_key?(info.auras, 1)
    refute Map.has_key?(info, :stun_breakout)
  end

  # Build 16042 keeps these scripted and quest effects until explicitly removed.
  for {name, spell_id, row_id} <- [
        {"Diffuse Bomb", 29_217, 163_681},
        {"Q9373 Holoparrot Withdrawal Stun", 65_023, 162_152}
      ] do
    test "#{name} has no direction or early breakout when applied as an aura" do
      aura = table_stun(unquote(spell_id), unquote(row_id))
      assert aura.duration == 0

      {info, packets, _} = PlayerAuras.apply(%{auras: %{}}, @guid, aura, 0)
      assert %{1 => %{cc_state: 0, expires_at: nil}} = info.auras
      assert List.keyfind(packets, :server_entity_cc_state_set, 1)
      refute List.keyfind(packets, :server_cc_state_stun_direction, 1)
      refute Map.has_key?(info, :stun_breakout)
      assert ^info = PlayerAuras.stun_keys(info, 1, 1, 250)
      assert {^info, [], %{}} = PlayerAuras.stun_tick(info, @guid, 1_000)
    end
  end

  test "the scripted Avatus Binding Strike Stun allows an individual breakout" do
    # The 16042 row is timed. docs/raids/datascape.md documents CC breaking
    # for the encounter. Releasing the other victims is a separate mechanic.
    aura = table_stun(45_055, 108_115)
    assert aura.duration == 3_300

    {info, packets, _} = PlayerAuras.apply(%{auras: %{}}, @guid, aura, 0)
    assert %{direction: direction, deadline: 3_300} = info.stun_breakout

    assert {:to_player, :server_cc_state_stun_direction, <<^direction>>} =
             List.keyfind(packets, :server_cc_state_stun_direction, 1)

    info =
      Enum.reduce(1..8, info, fn sample, info ->
        PlayerAuras.stun_keys(info, direction, 0, sample * 250)
      end)

    assert {%{auras: %{}}, _, %{events: [{:removed, %{effect_id: 108_115}, :broken}]}} =
             PlayerAuras.stun_tick(info, @guid, 2_000)
  end

  test "tap and hold in the same sample count once; held input repeats on the next sample" do
    {info, _, _} = PlayerAuras.apply(%{auras: %{}}, @guid, @stun, 0)
    direction = info.stun_breakout.direction
    info = PlayerAuras.stun_keys(info, direction, direction, 250)

    {info, [], %{}} = PlayerAuras.stun_tick(info, @guid, 250)
    assert info.stun_breakout.correct == 1

    assert {%{auras: %{}}, _, %{events: [{:removed, _, :broken}]}} =
             PlayerAuras.stun_tick(info, @guid, 500)
  end

  test "wrong keys never escape alone, and input at the deadline does not prevent expiry" do
    {info, _, _} = PlayerAuras.apply(%{auras: %{}}, @guid, @stun, 0)
    direction = info.stun_breakout.direction
    wrong = Enum.find([1, 2, 4, 8], &(&1 != direction))
    # In the client's sample, a wrong held key overrides the correct tap.
    info = PlayerAuras.stun_keys(info, direction, wrong, 250)

    info =
      Enum.reduce([250, 500, 750], info, fn now, info ->
        {info, [], %{}} = PlayerAuras.stun_tick(info, @guid, now)
        assert info.stun_breakout.correct == 0
        info
      end)

    assert ^info = PlayerAuras.stun_keys(info, direction, direction, 1_000)
    assert {^info, [], %{}} = PlayerAuras.stun_tick(info, @guid, 1_000)

    assert {expired, _, %{events: [{:removed, _, :expired}]}} =
             PlayerAuras.expire(info, @guid, 1_000)

    assert expired.auras == %{}
    assert ^expired = PlayerAuras.stun_keys(expired, direction, direction, 1_001)
  end

  test "a trailing held sample cannot break before its release update can arrive" do
    {info, _, _} = PlayerAuras.apply(%{auras: %{}}, @guid, %{@stun | duration: 2_000}, 0)
    direction = info.stun_breakout.direction
    info = PlayerAuras.stun_keys(info, 0, direction, 750)

    {info, [], %{}} = PlayerAuras.stun_tick(info, @guid, 1_270)
    assert info.stun_breakout.correct == 2
    assert %{1 => %{cc_state: 0}} = info.auras

    info = PlayerAuras.stun_keys(info, 0, 0, 1_300)
    {info, [], %{}} = PlayerAuras.stun_tick(info, @guid, 1_300)
    assert info.stun_breakout.correct == 2
    assert %{1 => %{cc_state: 0}} = info.auras
  end

  test "two silent samples let three correct taps break a two-second Stun" do
    {info, _, _} = PlayerAuras.apply(%{auras: %{}}, @guid, %{@stun | duration: 2_000}, 0)
    direction = info.stun_breakout.direction

    {info, [], %{}} = PlayerAuras.stun_tick(info, @guid, 250)
    {info, [], %{}} = PlayerAuras.stun_tick(info, @guid, 500)

    info =
      Enum.reduce([750, 1_000], info, fn now, info ->
        info = PlayerAuras.stun_keys(info, direction, 0, now)
        {info, [], %{}} = PlayerAuras.stun_tick(info, @guid, now)
        info
      end)

    info = PlayerAuras.stun_keys(info, direction, 0, 1_250)

    assert {%{auras: %{}}, _, %{events: [{:removed, _, :broken}]}} =
             PlayerAuras.stun_tick(info, @guid, 1_250)
  end

  for {name, wrong_at} <- [{"between zone ticks", 265}, {"in the same receive window", 505}] do
    test "separate wrong and correct samples stay separate #{name}" do
      {info, _, _} = PlayerAuras.apply(%{auras: %{}}, @guid, @stun, 0)
      direction = info.stun_breakout.direction
      wrong = Enum.find([1, 2, 4, 8], &(&1 != direction))

      {info, [], %{}} = PlayerAuras.stun_tick(info, @guid, 260)
      info = PlayerAuras.stun_keys(info, wrong, 0, unquote(wrong_at))
      info = PlayerAuras.stun_keys(info, direction, 0, 505)

      assert {%{auras: %{}}, _, %{events: [{:removed, _, :broken}]}} =
               PlayerAuras.stun_tick(info, @guid, 510)
    end
  end

  test "a delayed Zap held sample cannot count before Gate's first sample" do
    zap = %{@stun | spell4_id: 41_438, duration: 2_500}
    gate = %{@stun | effect_unique_id: 2, cast_id: 2, spell4_id: 30_436, duration: 3_250}
    {info, _, _} = PlayerAuras.apply(%{auras: %{}}, @guid, zap, 0)
    direction = info.stun_breakout.direction
    {info, _, _} = PlayerAuras.apply(info, @guid, gate, 310)

    # Force the worst case where both prompts rolled the same direction.
    info = put_in(info.stun_breakout.direction, direction)
    assert ^info = PlayerAuras.stun_keys(info, 0, direction, 330)
    assert ^info = PlayerAuras.stun_keys(info, direction, 0, 559)

    accepted = PlayerAuras.stun_keys(info, direction, 0, 560)
    assert [{1, ^direction, 0}] = accepted.stun_breakout.samples

    {still_stunned, [], %{}} = PlayerAuras.stun_tick(info, @guid, 2_310)
    assert %{2 => %{expires_at: 3_560}} = still_stunned.auras
    assert %{id: 2, samples: [], correct: 0} = still_stunned.stun_breakout
  end

  test "Zap expiring does not discard Gate's newer breakout" do
    zap = %{@stun | spell4_id: 41_438, effect_id: 125_183, duration: 2_500}

    gate = %{
      @stun
      | effect_unique_id: 2,
        effect_id: 100_836,
        cast_id: 2,
        spell4_id: 30_436,
        duration: 3_250
    }

    {info, _, _} = PlayerAuras.apply(%{auras: %{}}, @guid, zap, 0)
    {info, _, _} = PlayerAuras.apply(info, @guid, gate, 2_000)
    assert %{id: 2, direction: direction, deadline: 5_250} = info.stun_breakout
    info = PlayerAuras.stun_keys(info, direction, 0, 2_250)
    breakout = info.stun_breakout
    {remove_op, zap_remove} = AuraPackets.cc_remove(@guid, zap)
    {^remove_op, gate_remove} = AuraPackets.cc_remove(@guid, gate)

    # If both expire in one sweep, Gate cannot survive and no removal is deferred.
    {ended, packets, _} = PlayerAuras.expire(info, @guid, 5_250)
    assert ended.auras == %{}
    refute Map.has_key?(ended, :deferred_stun_removals)
    removals = MapSet.new(Enum.filter(packets, &(elem(&1, 1) == remove_op)))

    assert removals ==
             MapSet.new([{:to_all, remove_op, zap_remove}, {:to_all, remove_op, gate_remove}])

    {info, packets, %{events: [{:removed, %{effect_unique_id: 1}, :expired}]}} =
      PlayerAuras.expire(info, @guid, 2_500)

    assert %{2 => %{expires_at: 5_250}} = info.auras
    refute Map.has_key?(info.auras, 1)
    assert ^breakout = info.stun_breakout

    assert [{:to_others, ^remove_op, ^zap_remove}] =
             Enum.filter(packets, &(elem(&1, 1) == remove_op))

    assert Enum.any?(packets, &match?({:to_all, :server_spell_buff_remove_single, _}, &1))
    assert Enum.any?(packets, &match?({:to_all, :server_combat_log, _}, &1))

    # A fresh prompt must also be preceded by the removal deferred to the victim.
    replacement = %{gate | effect_unique_id: 3, cast_id: 3}
    {replaced, packets, _} = PlayerAuras.apply(info, @guid, replacement, 2_600)
    refute Map.has_key?(replaced, :deferred_stun_removals)

    assert [
             {:to_player, ^remove_op, ^zap_remove},
             {:to_all, ^remove_op, ^gate_remove},
             {:to_player, :server_cc_state_stun_direction, _},
             {:to_all, :server_entity_cc_state_set, _}
           ] =
             Enum.filter(packets, fn {_, opcode, _} ->
               opcode in [remove_op, :server_cc_state_stun_direction, :server_entity_cc_state_set]
             end)

    info = PlayerAuras.stun_keys(info, direction, 0, 2_505)
    assert %{id: 2, samples: [_, _]} = info.stun_breakout

    info =
      Enum.reduce(3..8, info, fn sample, info ->
        PlayerAuras.stun_keys(info, direction, 0, 2_000 + sample * 250)
      end)

    {broken, packets, %{events: [{:removed, %{effect_unique_id: 2}, :broken}]}} =
      PlayerAuras.stun_tick(info, @guid, 4_000)

    assert broken.auras == %{}
    refute Map.has_key?(broken, :deferred_stun_removals)

    assert [{:to_player, ^remove_op, ^zap_remove}, {:to_all, ^remove_op, ^gate_remove}] =
             Enum.filter(packets, &(elem(&1, 1) == remove_op))
  end

  test "Purify removing Gold Swell preserves the newer Pounce prompt" do
    gold_row = Enum.find(Store.get_spell4_effects(41_739), &(&1.id == 93_912))
    pounce_row = Enum.find(Store.get_spell4_effects(41_720), &(&1.id == 93_814))
    purify = Enum.find(Store.get_spell4_effects(38_881), &(&1.id == 85_841))
    caster = %{guid: @guid}
    target = %{unit: caster, effects: []}

    assert {_,
            [
              {:remove_auras, @guid, {:spell_class, 38} = selector, :dispelled, [limit: 2] = opts}
            ], []} =
             AuraEffects.apply(
               purify,
               purify.id,
               target,
               0,
               %{id: 38_881},
               caster,
               {[target], [], []}
             )

    gold = AuraEffects.aura(gold_row, 1, %{id: 41_739}, caster, %{cc_state: 0, cast_id: 1})
    pounce = AuraEffects.aura(pounce_row, 2, %{id: 41_720}, caster, %{cc_state: 0, cast_id: 2})
    now = System.monotonic_time(:millisecond)
    {info, _, _} = PlayerAuras.apply(%{auras: %{}}, @guid, gold, now - 1_000)
    {info, _, _} = PlayerAuras.apply(info, @guid, pounce, now - 500)
    assert %{id: 2, direction: direction} = info.stun_breakout
    info = PlayerAuras.stun_keys(info, direction, 0, now - 250)
    breakout = info.stun_breakout

    {info, packets, %{events: [{:removed, %{effect_unique_id: 1}, :dispelled}]}} =
      PlayerAuras.remove(info, @guid, selector, :dispelled, opts)

    assert Map.keys(info.auras) == [2]
    assert ^breakout = info.stun_breakout
    {remove_op, gold_remove} = AuraPackets.cc_remove(@guid, gold)
    {^remove_op, pounce_remove} = AuraPackets.cc_remove(@guid, pounce)

    assert [{:to_others, ^remove_op, ^gold_remove}] =
             Enum.filter(packets, &(elem(&1, 1) == remove_op))

    assert Enum.any?(packets, &match?({:to_all, :server_spell_buff_remove, _}, &1))
    assert Enum.any?(packets, &match?({:to_all, :server_combat_log, _}, &1))

    {info, packets, _} = PlayerAuras.expire(info, @guid, breakout.deadline)
    assert info.auras == %{}
    refute Map.has_key?(info, :deferred_stun_removals)

    assert [{:to_player, ^remove_op, ^gold_remove}, {:to_all, ^remove_op, ^pounce_remove}] =
             Enum.filter(packets, &(elem(&1, 1) == remove_op))
  end

  for {reason, resumed_at, taps} <- [{:broken, 1_750, 3}, {:expired, 2_750, 1}] do
    test "Gate can break after the newer Zap ends by #{reason}" do
      gate = %{@stun | spell4_id: 30_436, effect_id: 100_836, duration: 3_250}

      zap = %{
        @stun
        | effect_unique_id: 2,
          effect_id: 125_183,
          cast_id: 2,
          spell4_id: 41_438,
          duration: 2_500
      }

      {info, _, _} = PlayerAuras.apply(%{auras: %{}}, @guid, gate, 0)
      {info, _, _} = PlayerAuras.apply(info, @guid, zap, 250)
      resumed_at = unquote(resumed_at)

      {info, packets, %{events: [{:removed, %{effect_unique_id: 2}, unquote(reason)}]}} =
        if unquote(reason) == :broken do
          direction = info.stun_breakout.direction

          info =
            Enum.reduce(1..6, info, fn sample, info ->
              PlayerAuras.stun_keys(info, direction, 0, 250 + sample * 250)
            end)

          PlayerAuras.stun_tick(info, @guid, resumed_at)
        else
          PlayerAuras.expire(info, @guid, resumed_at)
        end

      assert %{1 => %{applied_at: 0, expires_at: 3_250}} = info.auras
      refute Map.has_key?(info.auras, 2)

      assert %{id: 1, started_at: ^resumed_at, deadline: 3_250, direction: direction, samples: []} =
               info.stun_breakout

      {remove, zap_remove} = AuraPackets.cc_remove(@guid, zap)
      {^remove, gate_remove} = AuraPackets.cc_remove(@guid, gate, false)
      {set, gate_set} = AuraPackets.cc_set(@guid, gate)
      remaining = 3_250 - resumed_at
      duration = <<1::little-32, 1::little-32, remaining::little-32, @guid::little-32>>

      assert [
               {:to_all, ^remove, ^zap_remove},
               {:to_player, ^remove, ^gate_remove},
               {:to_player, :server_spell_update_effect_duration, ^duration},
               {:to_player, :server_cc_state_stun_direction, <<^direction>>},
               {:to_player, ^set, ^gate_set},
               {:to_player, ^set, ^gate_set}
             ] =
               Enum.filter(packets, fn {_, opcode, _} ->
                 opcode in [
                   remove,
                   set,
                   :server_spell_update_effect_duration,
                   :server_cc_state_stun_direction
                 ]
               end)

      assert ^info = PlayerAuras.stun_keys(info, direction, 0, resumed_at + 100)

      info =
        Enum.reduce(1..unquote(taps), info, fn sample, info ->
          PlayerAuras.stun_keys(info, direction, 0, resumed_at + sample * 250)
        end)

      assert {%{auras: %{}}, _, %{events: [{:removed, %{effect_unique_id: 1}, :broken}]}} =
               PlayerAuras.stun_tick(info, @guid, resumed_at + unquote(taps) * 250)
    end
  end

  test "ending Zap does not re-arm an expired Gate still awaiting the aura sweep" do
    gate = %{@stun | spell4_id: 30_436, duration: 3_250}
    zap = %{@stun | effect_unique_id: 2, cast_id: 2, spell4_id: 41_438, duration: 2_500}
    {info, _, _} = PlayerAuras.apply(%{auras: %{}}, @guid, gate, 0)
    {info, _, _} = PlayerAuras.apply(info, @guid, zap, 2_000)
    direction = info.stun_breakout.direction

    info =
      Enum.reduce(1..6, info, fn sample, info ->
        PlayerAuras.stun_keys(info, direction, 0, 2_000 + sample * 250)
      end)

    {info, packets, %{events: [{:removed, %{effect_unique_id: 2}, :broken}]}} =
      PlayerAuras.stun_tick(info, @guid, 3_500)

    assert %{1 => %{expires_at: 3_250}} = info.auras
    refute Map.has_key?(info, :stun_breakout)
    refute List.keyfind(packets, :server_cc_state_stun_direction, 1)
  end

  test "replacing the tracked Stun clears its progress and sends the new prompt after removal" do
    second = %{@stun | effect_unique_id: 2, cast_id: 2, spell4_id: 27_947}
    {info, _, _} = PlayerAuras.apply(%{auras: %{}}, @guid, second, 100)
    assert %{id: 2, direction: direction} = info.stun_breakout
    info = PlayerAuras.stun_keys(info, direction, direction, 350)

    replacement = %{second | effect_unique_id: 3, cast_id: 3}
    {info, packets, _} = PlayerAuras.apply(info, @guid, replacement, 400)
    assert %{id: 3, direction: direction, correct: 0, samples: []} = info.stun_breakout

    assert [
             :server_entity_cc_state_remove,
             :server_cc_state_stun_direction,
             :server_entity_cc_state_set
           ] =
             for(
               {_, opcode, _} <- packets,
               opcode in [
                 :server_entity_cc_state_remove,
                 :server_cc_state_stun_direction,
                 :server_entity_cc_state_set
               ],
               do: opcode
             )

    assert {:to_player, :server_cc_state_stun_direction, <<^direction>>} =
             List.keyfind(packets, :server_cc_state_stun_direction, 1)
  end

  defp table_stun(spell_id, row_id) do
    {:ok, spell} = Store.get(:spells, spell_id)

    assert %{effectType: 4} =
             row = Enum.find(Store.get_spell4_effects(spell_id), &(&1.id == row_id))

    assert Map.get(row, :dataBits00, 0) == 0

    effect = AuraEffects.bounded(row, spell)
    assert AuraEffects.lasting?(effect)
    AuraEffects.aura(effect, 1, spell, %{guid: 2}, %{cc_state: 0, cast_id: 1})
  end
end

defmodule BezgelorWorld.Zone.StunBreakoutZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.{ClientOracle, PacketRegistry}
  alias BezgelorWorld.Handler.StunBreakoutHandler
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @melee_stun 2_029

  test "a correct Strike Dumb input breaks before the next sweep and checks persistence first" do
    {{world_id, instance_id} = zone, _} = start_zone()
    guid = enter_player(zone, 1, class: 2)

    assert %{durationTime: 500, effectType: 4} =
             Enum.find(Store.get_spell4_effects(31_625), &(&1.id == 58_904))

    # Keep the 330 ms input and the assertion in a single zone callback, so
    # natural expiry cannot make it look as if the packet removed the Stun.
    final =
      :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
        info = state.player_info[guid]
        started_at = System.monotonic_time(:millisecond) - 330

        mitigation = %{
          effect_unique_id: 100,
          spell4_id: 44_521,
          type: 11,
          duration: 5_000,
          persistence: [40_551],
          caster_guid: guid
        }

        stun = %{
          effect_unique_id: 101,
          spell4_id: 31_625,
          type: 4,
          duration: 500,
          cc_state: 0,
          caster_guid: guid
        }

        {info, _, _} = PlayerAuras.apply(info, guid, mitigation, started_at)
        {info, _, _} = PlayerAuras.apply(info, guid, stun, started_at)
        direction = info.stun_breakout.direction
        state = put_in(state.player_info[guid], info)
        {:noreply, state} = Instance.handle_cast({:stun_keys, guid, direction, 0}, state)
        state
      end)

    refute Map.has_key?(final.player_info[guid].auras, 101)
    refute Map.has_key?(final.player_info[guid].auras, 100)
    assert_receive {:sent, 1, :server_entity_cc_state_remove, _}
  end

  test "registered pressed-only packets clear a live stun through the zone aura tick" do
    {{world_id, instance_id} = zone, _} = start_zone()
    guid = enter_player(zone, 1)
    enter_player(zone, 2)

    zone_pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))

    # A real primary-target spell that applies a single two-second Stun.
    attacker = spawn_creature(world_id, ahead(player(zone, guid).position, 0.0, 2.0))

    send(
      zone_pid,
      {:creature_delayed_cast, attacker,
       %{spell4_id: @melee_stun, target_id: guid, user_initiated: false}}
    )

    assert_receive {:sent, 1, :server_cc_state_stun_direction, <<direction>>}, 1_000
    refute_receive {:sent, 2, :server_cc_state_stun_direction, _}, 0

    assert (handler = PacketRegistry.lookup(:client_cc_state_stun_update)) == StunBreakoutHandler
    conn = %{session_data: %{entity_guid: guid, world_id: world_id, instance_id: instance_id}}

    assert %{needed: 5, started_at: started_at, deadline: deadline} =
             zone_state(zone).player_info[guid].stun_breakout

    for sample <- 1..5 do
      eventually(fn -> System.monotonic_time(:millisecond) >= started_at + sample * 250 end, 600)
      assert {:ok, ^conn} = handler.handle(<<direction, 0>>, conn)
    end

    assert_receive {:sent, 1, :server_entity_cc_state_remove, _}, 600
    assert_receive {:sent, 1, :server_spell_buff_remove, _}, 600
    assert System.monotonic_time(:millisecond) < deadline
    refute Enum.any?(Instance.spell_state(zone, guid).auras, &(&1.spell4_id == @melee_stun))

    if ClientOracle.available?() do
      assert :ok = ClientOracle.accepts?(:server_cc_state_stun_direction, <<direction>>)
    end
  end
end
