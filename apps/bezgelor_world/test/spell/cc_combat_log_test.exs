defmodule BezgelorWorld.Spell.CCCombatLogTest do
  @moduledoc """
  Crowd control in the combat log (ServerCombatLog CombatLogCCState, type 1, read by the
  client at 0x14009f170): each entry decoded field by field, with the CCStateApplyRulesResult
  the client's enum gives each outcome (0 Ok, 4 Target_InfiniteInterruptArmor, 5
  Target_InterruptArmorReduced, 7 Stacking_DoesNotStack, 9 DiminishingReturns_TriggerCap; 10
  on a removal is ours).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Spell.{AuraPackets, Auras}
  alias BezgelorWorld.Zone.{Creatures, Instance, PlayerAuras}

  @kick 38_017
  @pos {1000.0, 10.0, 1000.0}
  @mob 0x4000_0001
  @me 0x2000_0001

  # CCState Knockdown 8 (its CCStates diminishing returns id is 8), Taunt 13 (10).
  @knockdown 8
  @taunt 13

  defp aura(opts) do
    %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 1,
      spell4_id: Keyword.get(opts, :spell4_id, 38_017),
      type: 17,
      cc_state: Keyword.get(opts, :cc, @knockdown),
      caster_guid: @me,
      cast_id: Keyword.get(opts, :cast, 1),
      duration: 10_000
    }
  end

  # CombatLogCCState: type 6, state 5, removed 1, interrupt armor u32, result 4, diminishing
  # returns 14, then the cast data (caster u32, target u32, spell4 18, combat result 4).
  defp decode(payload) do
    r = PacketReader.new(payload)
    {:ok, 1, r} = PacketReader.read_bits(r, 6)
    {:ok, state, r} = PacketReader.read_bits(r, 5)
    {:ok, removed, r} = PacketReader.read_bits(r, 1)
    {:ok, armor, r} = PacketReader.read_uint32(r)
    {:ok, result, r} = PacketReader.read_bits(r, 4)
    {:ok, dr, r} = PacketReader.read_bits(r, 14)
    {:ok, caster, r} = PacketReader.read_uint32(r)
    {:ok, target, r} = PacketReader.read_uint32(r)
    {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
    {:ok, combat_result, _r} = PacketReader.read_bits(r, 4)

    %{
      state: state,
      removed: removed == 1,
      interrupt_armor: armor,
      result: result,
      diminishing_returns: dr,
      caster: caster,
      target: target,
      spell4_id: spell4_id,
      combat_result: combat_result
    }
  end

  defp cc_entries(packets), do: for({:server_combat_log, data} <- packets, cc_entry?(data), do: decode(data))

  defp cc_entry?(data) do
    {:ok, type, _} = data |> PacketReader.new() |> PacketReader.read_bits(6)
    type == 1
  end

  describe "the result codes" do
    test "follow the client's CCStateApplyRulesResult" do
      assert AuraPackets.cc_result(:ok) == 0
      assert AuraPackets.cc_result(:target_immune) == 3
      assert AuraPackets.cc_result(:target_infinite_interrupt_armor) == 4
      assert AuraPackets.cc_result(:target_interrupt_armor_reduced) == 5
      assert AuraPackets.cc_result(:target_interrupt_armor_blocked) == 6
      assert AuraPackets.cc_result(:stacking_does_not_stack) == 7
      assert AuraPackets.cc_result(:diminishing_returns_trigger_cap) == 9
      assert AuraPackets.cc_result(:removed) == 10
    end
  end

  describe "aura events" do
    test "a CC that lands logs Ok with no interrupt armor taken" do
      {auras, events} = Auras.add(%{}, aura(cc: @knockdown), 0)

      assert [entry] = cc_entries(AuraPackets.for_events(@mob, events, auras))

      assert %{state: @knockdown, removed: false, interrupt_armor: 0, result: 0, diminishing_returns: 8} = entry
      assert %{caster: @me, target: @mob, spell4_id: 38_017, combat_result: 8} = entry
    end

    test "a CC that goes logs a removal (result 10)" do
      {auras, _} = Auras.add(%{}, aura(cc: @knockdown, cast: 9), 0)
      {auras, events} = Auras.remove(auras, {:cast_id, 9}, :removed)

      assert [entry] = cc_entries(AuraPackets.for_events(@mob, events, auras))
      assert %{state: @knockdown, removed: true, interrupt_armor: 0, result: 10, target: @mob} = entry
    end

    test "a CC the stacking rules turn away logs Stacking_DoesNotStack (7)" do
      entry =
        @mob
        |> AuraPackets.for_events([{:refused, aura(cc: @knockdown)}], %{})
        |> cc_entries()

      assert [%{state: @knockdown, removed: false, result: 7, interrupt_armor: 0}] = entry
    end

    @tag :client_oracle
    test "the client reads the entry" do
      {auras, events} = Auras.add(%{}, aura(cc: @knockdown), 0)

      for {:server_combat_log, data} = {op, _} <- AuraPackets.for_events(@mob, events, auras),
          do: assert(:ok = ClientOracle.accepts?(op, data))
    end
  end

  describe "a creature past its diminishing returns" do
    test "logs DiminishingReturns_TriggerCap (9) to its viewers" do
      now = System.monotonic_time(:millisecond)
      guid = 0x4000_0000 + System.unique_integer([:positive])
      CreatureViewers.add(guid, self())
      on_exit(fn -> CreatureViewers.remove(guid, self()) end)

      creature = %{
        entity: %{guid: guid},
        ai: %{state: :combat},
        # Three Taunts within the rolling 10 s window: a fourth is immune.
        cc_dr: %{@taunt => [now - 3_000, now - 2_000, now - 1_000]}
      }

      cs = %Creatures{creatures: %{guid => creature}}
      Creatures.apply_aura(cs, guid, aura(cc: @taunt), now)

      assert_receive {:"$gen_cast", {:send_packet, :server_combat_log, data}}, 1_000
      assert %{state: @taunt, result: 9, removed: false, diminishing_returns: 10, target: ^guid} = decode(data)
    end
  end

  test "player Taunt and Pacify track separate caps and reopen as the rolling window expires" do
    pacify = 14
    start = -100_000

    info =
      Enum.reduce([{0, 10_000}, {1_000, 7_500}, {2_000, 5_000}], %{auras: %{}}, fn
        {elapsed, duration}, info ->
          aura = aura(cc: @taunt, cast: elapsed + 1)
          {info, _, changes} = PlayerAuras.apply(info, @me, aura, start + elapsed)
          assert {:added, %{duration: ^duration}} = List.keyfind(changes.events, :added, 0)
          info
      end)

    {info, outbound, changes} =
      PlayerAuras.apply(info, @me, aura(cc: @taunt, cast: 4), start + 3_000)

    assert [{:to_all, :server_combat_log, data}] = outbound
    assert %{state: @taunt, result: 9, removed: false, diminishing_returns: 10} = decode(data)
    refute Enum.any?(Map.get(changes, :events, []), &match?({:added, _}, &1))

    {info, _, changes} = PlayerAuras.apply(info, @me, aura(cc: pacify, cast: 5), start + 4_000)
    assert {:added, %{duration: 10_000}} = List.keyfind(changes.events, :added, 0)

    {_, _, changes} = PlayerAuras.apply(info, @me, aura(cc: @taunt, cast: 6), start + 10_000)
    assert {:added, %{duration: 5_000}} = List.keyfind(changes.events, :added, 0)
  end

  describe "interrupt armor in a zone" do
    setup do
      {zone, world_id} = start_zone()
      player = enter_player(zone, 2, position: @pos, health: 100_000)
      {:ok, zone: zone, world_id: world_id, player: player}
    end

    test "a knockdown stopped by armor logs Target_InterruptArmorReduced (5), one point taken", ctx do
      creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0), health: 50_000, interrupt_armor: 2)
      view(creature, zone_state(ctx.zone).player_info[ctx.player].connection)
      flush_sent()

      cast(ctx.zone, ctx.player, @kick, creature)

      entries = eventually(fn -> collect(300, 2) |> knockdowns_on(creature) |> nonempty() end)

      assert [%{state: @knockdown, result: 5, interrupt_armor: 1, removed: false, caster: caster}] = entries
      assert caster == ctx.player
    end

    test "a knockdown on infinite armor logs Target_InfiniteInterruptArmor (4), no point taken", ctx do
      creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0), health: 50_000)
      :ok = Instance.update_creature(ctx.zone, creature, &Map.put(&1, :interrupt_armor, -1))
      view(creature, zone_state(ctx.zone).player_info[ctx.player].connection)
      flush_sent()

      cast(ctx.zone, ctx.player, @kick, creature)

      entries = eventually(fn -> collect(300, 2) |> knockdowns_on(creature) |> nonempty() end)

      assert [%{state: @knockdown, result: 4, interrupt_armor: 0, removed: false}] = entries
    end
  end

  # The knockdown entries for `creature` (a viewer added twice would get each twice).
  defp knockdowns_on(packets, creature),
    do: packets |> cc_entries() |> Enum.filter(&(&1.target == creature and &1.state == @knockdown)) |> Enum.uniq()

  defp nonempty([]), do: nil
  defp nonempty(list), do: list
end
