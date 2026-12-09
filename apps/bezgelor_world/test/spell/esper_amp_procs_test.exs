defmodule BezgelorWorld.Spell.EsperAmpProcsTest do
  @moduledoc """
  Three Esper AMPs whose proc triggers the server did not fire.

    * B-I-N-G-O (41579, report 593), text 364171: "Landing a critical hit with a Builder has a
      chance to generate 1 Psi Point." Trigger 49, group 235 (the builders).
    * Quick Response (61006, report 590), text 530840: "Landing a Critical Hit with a Finisher
      grants a chance to reduce your cooldowns." Trigger 49, group 252 (the damage finishers).
    * Follow Through (56992, report 179), text 531416: "Landing an Assault Finisher grants an
      Empower." Trigger 27, group 608 (the assault finishers).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.AI
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @bingo 41_579
  @bingo_point 32_822
  @quick_response 61_006
  @quick_response_cooldowns 61_007
  @follow_through 56_992
  @follow_through_empower 56_994
  @telekinetic_strike 32_893
  @telekinetic_storm {32_814, [32_828, 32_831, 32_832, 32_833, 32_834]}
  @pyrokinetic_flame {36_821, [43_973]}
  @crush 32_812
  @the_power 57_005
  @the_power_empower 57_006
  @mind_burst 32_809
  @psi_points 6

  setup do
    {zone, world_id} = start_zone()
    test = self()
    conn = spawn_link(fn -> forward(test) end)

    player =
      enter_player(zone, 1,
        position: @pos,
        health: 100_000,
        class: 3,
        level: 50,
        connection: conn
      )

    mob = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 10_000_000, level: 50)
    {:ok, zone: zone, player: player, mob: mob}
  end

  defp forward(test) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, data}} -> send(test, {:start, data})
      _ -> :ok
    end

    forward(test)
  end

  defp starts(acc \\ []) do
    receive do
      {:start, data} ->
        {:ok, _cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell4, _} = PacketReader.read_bits(reader, 18)
        starts([spell4 | acc])
    after
      0 -> acc
    end
  end

  # Every hit a critical one, as far as the crit chance cap allows.
  defp always_crit(ctx) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[ctx.player].properties, &Map.put(&1, 34, 1.0e9))
    end)
  end

  defp take_amp(ctx, amp) do
    cast(ctx.zone, ctx.player, {:spell4, amp}, ctx.player, 90)

    eventually(
      fn ->
        zone_state(ctx.zone).player_info[ctx.player]
        |> Map.get(:auras, %{})
        |> Map.values()
        |> Enum.any?(&(&1.spell4_id == amp))
      end,
      5_000,
      "no AMP aura"
    )

    starts()
  end

  # Press `spell4` up to `tries` times; true as soon as a cast of `wanted` is seen.
  defp casts?(ctx, spell4, wanted, tries) do
    Enum.any?(1..tries, fn n ->
      Instance.change_vital(
        ctx.zone,
        ctx.player,
        @psi_points,
        if(spell4 == @mind_burst, do: 5, else: -5)
      )

      cast(ctx.zone, ctx.player, {:spell4, spell4}, ctx.mob, n)
      Process.sleep(2_200)
      wanted in starts()
    end)
  end

  test "B-I-N-G-O: a Builder's critical hit gives a Psi Point more", ctx do
    take_amp(ctx, @bingo)
    always_crit(ctx)
    assert casts?(ctx, @telekinetic_strike, @bingo_point, 6)
  end

  test "Quick Response: a Finisher's critical hit casts its cooldown reduction", ctx do
    take_amp(ctx, @quick_response)
    always_crit(ctx)
    assert casts?(ctx, @mind_burst, @quick_response_cooldowns, 6)
  end

  test "Quick Response: a Builder's critical hit does not", ctx do
    take_amp(ctx, @quick_response)
    always_crit(ctx)
    refute casts?(ctx, @telekinetic_strike, @quick_response_cooldowns, 3)
  end

  test "Follow Through: an Assault Finisher's hit grants the Empower", ctx do
    take_amp(ctx, @follow_through)
    assert casts?(ctx, @mind_burst, @follow_through_empower, 2)
  end

  test "Follow Through: a Builder's hit does not", ctx do
    take_amp(ctx, @follow_through)
    refute casts?(ctx, @telekinetic_strike, @follow_through_empower, 2)
  end

  # The Power! (57005, report 582) is on the critical-hit trigger the server already fires.
  test "The Power!: a critical hit grants the Empower", ctx do
    take_amp(ctx, 57_005)
    always_crit(ctx)
    assert casts?(ctx, @telekinetic_strike, 57_006, 6)
  end

  test "The Power!: only its Storm listener fires on a Telekinetic Storm critical tick", ctx do
    take_amp(ctx, @the_power)
    id = start_damage_field(ctx, @telekinetic_storm)

    ordinary = damage_tick(ctx, id, 0.0)
    assert proc_fires(ordinary, ctx.player, @the_power) == %{135_885 => 0, 208_461 => 0}

    critical = damage_tick(ctx, id, 1.0)
    assert proc_fires(critical, ctx.player, @the_power) == %{135_885 => 0, 208_461 => 1}
    eventually(fn -> @the_power_empower in starts() end)

    eventually(fn ->
      zone_state(ctx.zone).player_info[ctx.player].auras
      |> Map.values()
      |> Enum.any?(&(&1.spell4_id == @the_power_empower and &1.caster_guid == ctx.player))
    end)
  end

  test "Quick Response: a critical Telekinetic Storm tick shortens a running cooldown", ctx do
    take_amp(ctx, @quick_response)
    id = start_damage_field(ctx, @telekinetic_storm)

    # Seed a running group-179 timer without imposing Crush's global cooldown.
    {world, instance} = ctx.zone
    deadline = now_ms() + 35_000

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      put_in(state.player_info[ctx.player].caster.cooldowns[@crush], deadline)
    end)

    ordinary = damage_tick(ctx, id, 0.0)
    assert proc_fires(ordinary, ctx.player, @quick_response) == %{148_158 => 0}
    assert ordinary.player_info[ctx.player].caster.cooldowns[@crush] == deadline

    before_crit = now_ms()
    critical = damage_tick(ctx, id, 1.0)
    assert proc_fires(critical, ctx.player, @quick_response) == %{148_158 => 1}

    reduced =
      eventually(fn ->
        earlier = zone_state(ctx.zone).player_info[ctx.player].caster.cooldowns[@crush]
        if is_integer(earlier) and earlier < deadline, do: earlier
      end)

    # Allow for the time spent scheduling the proc cast and observing its result.
    expected = before_crit + round((deadline - before_crit) * 0.55)
    assert_in_delta reduced, expected, now_ms() - before_crit + 1
  end

  test "B-I-N-G-O: a critical Pyrokinetic Flame tick adds one Psi Point", ctx do
    take_amp(ctx, @bingo)
    id = start_damage_field(ctx, @pyrokinetic_flame, ground?: true)

    # The root cast gives one Psi independently of the field's ticks.
    eventually(fn -> psi_points(zone_state(ctx.zone), ctx.player) == 2 end)

    ordinary = damage_tick(ctx, id, 0.0)
    assert proc_fires(ordinary, ctx.player, @bingo) == %{93_646 => 0}
    assert psi_points(ordinary, ctx.player) == 2

    critical = damage_tick(ctx, id, 1.0)
    assert proc_fires(critical, ctx.player, @bingo) == %{93_646 => 1}
    eventually(fn -> psi_points(zone_state(ctx.zone), ctx.player) == 3 end)
  end

  test "B-I-N-G-O: a Flame tick cannot proc on a leashing target", ctx do
    take_amp(ctx, @bingo)
    id = start_damage_field(ctx, @pyrokinetic_flame, ground?: true)
    eventually(fn -> psi_points(zone_state(ctx.zone), ctx.player) == 2 end)
    damage_tick(ctx, id, 0.0)

    # Keep the return journey active through the creature tick before the aura sweep.
    :ok =
      Instance.update_creature(ctx.zone, ctx.mob, fn creature ->
        spot = creature.entity.position
        home = ahead(spot, 0.0, 200.0)
        now = now_ms()

        %{creature | ai: AI.start_evade(creature.ai)}
        |> Map.put(:leash_position, home)
        |> Map.put(:move, %{from: spot, to: home, started_at: now, arrives_at: now + 60_000})
      end)

    blocked = damage_tick(ctx, id, 1.0, :evading)
    assert proc_fires(blocked, ctx.player, @bingo) == %{93_646 => 0}
    assert psi_points(blocked, ctx.player) == 2
  end

  defp start_damage_field(ctx, {spell4, fields}, opts \\ []) do
    # Start with no crit, even if the zone gets to the first tick before we do.
    {world, instance} = ctx.zone

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(
        state.player_info[ctx.player].properties,
        &Map.merge(&1, %{34 => 0.0, 102 => 0.0})
      )
    end)

    :ok =
      Instance.update_creature(ctx.zone, ctx.mob, fn creature ->
        update_in(creature.entity, fn entity ->
          Map.update(
            entity,
            :properties,
            %{43 => 0.0, 105 => 0.0},
            &Map.merge(&1, %{43 => 0.0, 105 => 0.0})
          )
        end)
      end)

    Instance.change_vital(ctx.zone, ctx.player, @psi_points, 1)
    request = %{spell4_id: spell4, target_id: ctx.mob, client_cast_id: 1}

    request =
      if opts[:ground?],
        do: Map.put(request, :ground_position, ahead(@pos, 0.0, 4.0)),
        else: request

    Instance.cast_spell(ctx.zone, ctx.player, request)

    %{effect_unique_id: id} =
      eventually(fn ->
        ctx.zone
        |> creature(ctx.mob)
        |> Map.get(:auras, %{})
        |> Map.values()
        |> Enum.find(fn aura ->
          aura.spell4_id in fields and match?(%{periodic: %{effect: %{effectType: 8}}}, aura)
        end)
      end)

    id
  end

  defp damage_tick(%{zone: {world, instance}, mob: mob}, id, crit, expected \\ :landed) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      before = state.zone_creatures.creatures[mob].entity.health
      at = now_ms()

      prepared =
        update_in(state.zone_creatures.creatures[mob].auras[id], fn aura ->
          aura
          |> put_in([:periodic, :caster, :properties, 34], 0.0)
          |> put_in([:periodic, :caster, :properties, 102], crit)
          |> Map.put(:next_tick_at, at)
        end)

      {:noreply, after_tick} = Instance.handle_info({:creature_tick, 1}, prepared)
      victim = after_tick.zone_creatures.creatures[mob]

      case expected do
        :landed ->
          assert victim.entity.health < before

        :evading ->
          assert victim.ai.state == :evade
          assert victim.entity.health == before
          assert victim.auras[id].next_tick_at > at
      end

      after_tick
    end)
  end

  defp psi_points(state, player), do: state.player_info[player].vitals[@psi_points]
  defp now_ms, do: System.monotonic_time(:millisecond)

  defp proc_fires(state, player, amp) do
    for %{spell4_id: ^amp, effect_id: id, proc: proc} <-
          Map.values(state.player_info[player].auras),
        into: %{},
        do: {id, Map.get(proc, :fired, 0)}
  end

  # True Sight (57786, report 583), text 533085: "While at or above 3 Psi Points gain an
  # Empower." Trigger 95 (the client's "OnResource1Gain test" row names it), condition 23651.
  test "True Sight: a Psi Point gained at three or more grants the Empower", ctx do
    take_amp(ctx, 57_786)
    Instance.change_vital(ctx.zone, ctx.player, @psi_points, 2)
    cast(ctx.zone, ctx.player, {:spell4, @telekinetic_strike}, ctx.mob, 1)
    Process.sleep(2_200)
    assert 57_787 in starts()
  end

  test "True Sight: below three Psi Points there is none", ctx do
    take_amp(ctx, 57_786)
    cast(ctx.zone, ctx.player, {:spell4, @telekinetic_strike}, ctx.mob, 1)
    Process.sleep(2_200)
    refute 57_787 in starts()
  end

  test "the switch: esper_amp_procs off fires none of them", ctx do
    Application.put_env(:bezgelor_world, :esper_amp_procs, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :esper_amp_procs) end)
    take_amp(ctx, @follow_through)
    refute casts?(ctx, @mind_burst, @follow_through_empower, 2)
  end
end
