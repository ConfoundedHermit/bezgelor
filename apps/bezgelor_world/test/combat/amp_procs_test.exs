defmodule BezgelorWorld.Combat.AmpProcsTest do
  @moduledoc """
  AMPs that act when the player lands a hit, in a real zone instance: the AMP's augment spell is
  put on the player as `Zone.SpecHooks` puts it (a `{:spec_auras, ...}` message), the player casts
  class abilities at a creature, and the AMP's proc shows as the player's cast of its spell
  (ServerSpellStart). An AMP that names the abilities setting it off (Proc dataBits07/08,
  `Spell.Procs`) fires for those and not for the others; a damage-over-time tick is not a direct
  hit (spell group 333). An AMP fires again after its window (dataBits04, dataBits05), not once,
  and only when its conditions hold (dataBits06 on its target, dataBits09 on the holder).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @pos {1000.0, 10.0, 1000.0}
  # Resource1 (Kinetic Energy, Volatility, Psi Points, Actuators), Suit Power, Spell Power, Focus.
  @resources [{6, 1_000}, {8, 100}, {9, 100}, {15, 1_000}]
  @max_health 50_000_000

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  # A level 50 player of `class` with `amp`'s augment spell on, and a creature 4 m in front of it
  # (at `percent` of its health, a fifth by default) as its target.
  defp fighter(ctx, class, id, amp, percent \\ 20) do
    player = enter_player(ctx.zone, id, class: class, level: 50, position: @pos, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0), health: @max_health, level: 50)

    :ok =
      Instance.update_creature(ctx.zone, creature, fn c ->
        %{c | entity: %{c.entity | health: div(@max_health * percent, 100)}}
      end)

    view(creature, zone_state(ctx.zone).player_info[player].connection)
    Instance.set_target(ctx.zone, player, creature)

    {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
    {world_id, instance} = ctx.zone
    send(GenServer.whereis(Instance.via_tuple(world_id, instance)), {:spec_auras, player, [], [augment]})

    eventually(
      fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == augment and is_map(&1[:proc]))) end,
      5_000,
      "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
    )

    {player, creature}
  end

  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}

  defp start_of(data) do
    r = PacketReader.new(data)
    {:ok, _id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {spell4, caster}
  end

  # Cast the ability (Spell4Base `base`) at the creature and collect `ms` of packets: the Spell4 ids
  # the player started casting.
  defp cast_at(ctx, id, player, creature, base, n, ms) do
    for {vital, amount} <- @resources, do: Instance.change_vital(ctx.zone, player, vital, amount)
    :ok = Instance.update_entity(ctx.zone, player, &%{&1 | health: max(&1.max_health, 1)})
    flush_sent()
    cast(ctx.zone, player, base, creature, n)
    for {:server_spell_start, d} <- collect(ms, id), {spell4, ^player} <- [start_of(d)], do: spell4
  end

  defp hurt?(ctx, creature, before), do: creature(ctx.zone, creature).entity.health < before

  defp health(ctx, creature), do: creature(ctx.zone, creature).entity.health

  test "Spellslinger, Trigger Fingers: Quick Draw sets it off, Flame Burst does not", ctx do
    # AMP 202: trigger 12, spell group 558 (Rapid Fire's and Quick Draw's damage), proc 76053.
    {player, creature} = fighter(ctx, 7, 701, 202)

    # Give Flame Burst its real readiness aura without landing a setup hit that might proc the AMP.
    Instance.cast_spell(ctx.zone, player, %{
      spell4_id: 69_706,
      target_id: player,
      user_initiated: false
    })

    eventually(fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == 69_706)) end)

    before = health(ctx, creature)
    started = cast_at(ctx, 701, player, creature, 30_666, 1, 2_500)
    assert 46_690 in started, "Flame Burst did not start: #{inspect(started)}"
    assert hurt?(ctx, creature, before), "Flame Burst did not hit"
    refute 76_053 in started, "Trigger Fingers went off on Flame Burst"

    started = cast_at(ctx, 701, player, creature, 27_638, 2, 2_500)
    assert 76_053 in started, "Trigger Fingers did not go off on Quick Draw: #{inspect(started)}"
    assert_consistent(ctx.zone, grace_ms: 800)
  end

  test "Esper, The Humanity: a Finisher (Mind Burst) sets it off, Telekinetic Strike does not", ctx do
    # AMP 343: trigger 12, spell group 236 (the Finishers), proc 41668 (damage at the foe).
    {player, creature} = fighter(ctx, 3, 301, 343)

    before = health(ctx, creature)
    started = cast_at(ctx, 301, player, creature, 19_102, 1, 3_000)
    assert hurt?(ctx, creature, before), "Telekinetic Strike did not hit: #{inspect(started)}"
    refute 41_668 in started, "The Humanity went off on Telekinetic Strike"

    started = cast_at(ctx, 301, player, creature, 19_019, 2, 3_000)
    assert 41_668 in started, "The Humanity did not go off on Mind Burst: #{inspect(started)}"
    assert_consistent(ctx.zone, grace_ms: 800)
  end

  test "Spellslinger, Trigger Fingers goes off on every Quick Draw, not once (once every 500 ms)", ctx do
    {player, creature} = fighter(ctx, 7, 702, 202)

    for n <- 1..3 do
      started = cast_at(ctx, 702, player, creature, 27_638, n, 2_000)
      assert 76_053 in started, "Trigger Fingers did not go off on Quick Draw #{n}: #{inspect(started)}"
    end
  end

  test "Esper, The Humanity: only on a foe below 30% health (its dataBits06, on the foe)", ctx do
    # Prerequisite 38171: health < 30, on the proc's target (4: the foe hit).
    {player, creature} = fighter(ctx, 3, 302, 343, 50)
    started = cast_at(ctx, 302, player, creature, 19_019, 1, 3_000)
    assert 32_809 in started, "Mind Burst did not start: #{inspect(started)}"
    refute 41_668 in started, "The Humanity went off on a foe at half health"

    :ok =
      Instance.update_creature(ctx.zone, creature, fn c -> %{c | entity: %{c.entity | health: div(@max_health, 4)}} end)

    started = cast_at(ctx, 302, player, creature, 19_019, 2, 3_000)
    assert 41_668 in started, "The Humanity did not go off on a foe at a quarter of its health: #{inspect(started)}"
  end

  test "Medic, Scalpel! Forceps!: Devastator Probes' ticks do not set it off, Discharge does", ctx do
    # AMP 728: trigger 12, spell group 333 (direct hits), proc 60885. Devastator Probes' damage is a
    # damage-over-time (41471, a tick every 2 s), not a direct hit.
    {player, creature} = fighter(ctx, 4, 401, 728)

    before = health(ctx, creature)
    started = cast_at(ctx, 401, player, creature, 25_666, 1, 5_000)
    assert hurt?(ctx, creature, before), "Devastator Probes did not tick: #{inspect(started)}"
    refute 60_885 in started, "Scalpel! Forceps! went off on a Devastator Probes tick"

    started = cast_at(ctx, 401, player, creature, 38_201, 2, 2_500)
    assert 60_885 in started, "Scalpel! Forceps! did not go off on Discharge: #{inspect(started)}"
  end

  # Cast a heal (Spell4Base `base`) at the player, wounded to half health first: the Spell4 ids it
  # started casting within `ms`.
  defp heal_self(ctx, id, player, base, n, ms) do
    for {vital, amount} <- @resources, do: Instance.change_vital(ctx.zone, player, vital, amount)
    :ok = Instance.update_entity(ctx.zone, player, &%{&1 | health: div(&1.max_health, 2)})
    flush_sent()
    cast(ctx.zone, player, base, player, n)
    for {:server_spell_start, d} <- collect(ms, id), {spell4, ^player} <- [start_of(d)], do: spell4
  end

  test "Medic, Scalpel! Forceps!: a direct heal (Emission) gives its heal buff, Mending Probes' ticks do not", ctx do
    # AMP 728's trigger-20 row: a heal landed, spell group 248 (direct heals), proc 60884.
    {player, _creature} = fighter(ctx, 4, 403, 728)

    started = heal_self(ctx, 403, player, 25_530, 1, 5_000)
    assert 41_333 in started, "Mending Probes did not start: #{inspect(started)}"
    refute 60_884 in started, "Scalpel! Forceps! went off on Mending Probes"

    started = heal_self(ctx, 403, player, 38_210, 2, 2_500)
    assert 60_884 in started, "Scalpel! Forceps! did not go off on Emission: #{inspect(started)}"
  end

  test "Warrior, Full Force: Kick sets it off", ctx do
    # AMP 56: trigger 12, spell group 333, proc 60926 (Threaten).
    {player, creature} = fighter(ctx, 1, 101, 56)
    started = cast_at(ctx, 101, player, creature, 38_017, 1, 2_500)
    assert 60_926 in started, "Full Force did not go off on Kick: #{inspect(started)}"
  end

  test "Engineer, Enmity: Pulse Blast sets it off", ctx do
    # AMP 521: trigger 12, spell group 333, proc 57342 (Threatening).
    {player, creature} = fighter(ctx, 2, 201, 521)
    started = cast_at(ctx, 201, player, creature, 26_468, 1, 2_500)
    assert 57_342 in started, "Enmity did not go off on Pulse Blast: #{inspect(started)}"
  end

  test "Stalker, Killer Instinct: Impale sets it off", ctx do
    # AMP 797: trigger 12, spell group 333, proc 40925 (critical hit chance).
    {player, creature} = fighter(ctx, 5, 501, 797)
    started = cast_at(ctx, 501, player, creature, 23_161, 1, 2_500)
    assert 40_925 in started, "Killer Instinct did not go off on Impale: #{inspect(started)}"
  end

  test "Don't Call it a Comeback checks post-hit health and rearms", ctx do
    {stalker, attacker} = fighter(ctx, 5, 502, 830)
    zone = ctx.zone
    via = Instance.via_tuple(ctx.world_id, elem(zone, 1))
    clone = 41_015
    threshold = div(player(zone, stalker).max_health * 35, 100)
    set_player_health(zone, stalker, threshold + 2)

    hit = fn remaining ->
      # Use a settled NPC spell hit so mitigation and random rolls cannot move the threshold.
      send(
        GenServer.whereis(via),
        {:creature_spell_impact, attacker, stalker, [{:damage, stalker, 1, nil}], nil}
      )

      assert player(zone, stalker).health == remaining
    end

    listener = fn ->
      Enum.find(auras(ctx, stalker), fn {_id, aura} -> aura.effect_id == 91_694 end)
    end

    hit.(threshold + 1)
    assert {_, %{proc: %{window_at: nil, fired: 0}}} = listener.()
    refute Map.has_key?(Instance.spell_state(zone, stalker).cooldowns, clone)

    hit.(threshold)
    assert {proc_id, %{proc: %{window_at: first_window, fired: 1}}} = listener.()
    assert is_integer(first_window)

    hit.(threshold - 1)
    assert {^proc_id, %{proc: %{window_at: ^first_window, fired: 1}}} = listener.()

    clone_cast = fn ->
      Instance.spell_state(zone, stalker).auras
      |> Enum.find_value(fn aura ->
        if aura.spell4_id == clone and aura.effect_id == 205_900, do: aura.cast_id
      end)
    end

    first_cast = eventually(clone_cast)
    assert remaining = Instance.spell_state(zone, stalker).cooldowns[clone]
    assert remaining > 0

    # The listener has a one-second window and its child has a 45-second personal cooldown.
    # Age both instead of sleeping or bypassing cast admission.
    :sys.replace_state(via, fn state ->
      expired = System.monotonic_time(:millisecond) - 46_000

      state
      |> put_in([:player_info, stalker, :auras, proc_id, :proc, :window_at], expired)
      |> update_in([:player_info, stalker, :caster], fn caster ->
        %{caster | cooldowns: Map.put(caster.cooldowns, clone, expired)}
      end)
    end)

    hit.(threshold - 2)
    assert {^proc_id, %{proc: %{window_at: next_window, fired: 1}}} = listener.()
    assert is_integer(next_window) and next_window >= first_window

    eventually(fn ->
      cast_id = clone_cast.()
      cast_id != nil and cast_id != first_cast
    end)
  end
end
