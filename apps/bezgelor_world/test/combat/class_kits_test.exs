defmodule BezgelorWorld.Combat.ClassKitsTest do
  @moduledoc """
  Every class's level 1-15 kit against a creature, in a real zone instance: a
  level 15 player of each class casts each of its SpellLevel abilities (with
  full resources) at a hostile creature that fights back. Each cast must
  start (ServerSpellStart from the player), and after each one the zone's
  combat state must be consistent (`CombatCase.assert_consistent/1`: no
  negative health, no orphan or expired auras, no stuck combat flags, no
  dead casters with pending casts). Every packet sent is checked by the
  client's parser at the end.

  The headless-client sweep over the wire is `e2e/class_abilities_test.exs`
  (levels 1-6); this one covers levels 1-15 and the zone state, in-process.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.CastMethod
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 300_000

  @pos {1000.0, 10.0, 1000.0}
  # Resource1 (Kinetic Energy, Volatility, Psi Points, Actuators), Suit Power,
  # Spell Power, Focus.
  @resources [{6, 1_000}, {8, 100}, {9, 100}, {15, 1_000}]

  # Readiness for Atomic Spear, Breaching Strikes, Quick Burst, Atomize, Feedback
  # and Dual Shock, plus Combat Stealth.
  @cast_auras %{
    32_129 => 50_150,
    32_353 => 54_378,
    38_803 => 39_407,
    41_477 => 58_451,
    41_496 => 54_913,
    41_864 => 70_459,
    70_975 => 59_037
  }

  setup do
    previous = Application.fetch_env(:bezgelor_world, :innate_passives)
    Application.put_env(:bezgelor_world, :innate_passives, false)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :innate_passives, value)
        :error -> Application.delete_env(:bezgelor_world, :innate_passives)
      end
    end)

    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp kit(class) do
    class
    |> Store.get_class_spell_levels()
    |> Enum.filter(&(&1.characterLevel <= 15 and &1.prerequisiteId == 0))
    |> Enum.sort_by(& &1.characterLevel)
    |> Enum.flat_map(fn entry ->
      case Store.get(:spells, entry.spell4Id) do
        {:ok, spell4} -> [spell4]
        :error -> []
      end
    end)
    |> Enum.uniq_by(& &1.base_spell_id)
  end

  defp start_of(data) do
    r = PacketReader.new(data)
    {:ok, _id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {spell4, caster}
  end

  defp result_of(data) do
    r = PacketReader.new(data)
    {:ok, client_id, r} = PacketReader.read_uint32(r)
    {:ok, _spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, result, _} = PacketReader.read_bits(r, 9)
    {client_id, result}
  end

  # :started, {:rejected, results} or :timeout.
  defp await(id, player, spell4, n, deadline) do
    packets = collect(100, id)

    started? =
      Enum.any?(packets, fn
        {:server_spell_start, d} -> start_of(d) == {spell4.id, player}
        _ -> false
      end)

    results = for {:server_spell_cast_result, d} <- packets, {^n, r} <- [result_of(d)], do: r

    cond do
      started? -> :started
      results != [] -> {:rejected, results}
      System.monotonic_time(:millisecond) > deadline -> :timeout
      true -> await(id, player, spell4, n, deadline)
    end
  end

  # Focused tests cover Flame Burst's readiness window. Seed it for the sweep.
  defp prepare_cast(zone, player, _id, %{id: 46_690}, _target, _n),
    do: apply_cast_aura(zone, player, 69_706)

  # For the other gated casts, check the refusal before supplying the aura.
  defp prepare_cast(zone, player, id, spell4, target, n) do
    if aura = @cast_auras[spell4.id] do
      refused = n + 10_000
      cast(zone, player, spell4.base_spell_id, target, refused)
      deadline = System.monotonic_time(:millisecond) + 3_000
      assert await(id, player, spell4, refused, deadline) == {:rejected, [0x97]}

      apply_cast_aura(zone, player, aura)
    end
  end

  defp apply_cast_aura(zone, player, aura) do
    Instance.cast_spell(zone, player, %{spell4_id: aura, target_id: player, user_initiated: false})

    eventually(fn ->
      Enum.any?(Map.values(zone_state(zone).player_info[player].auras), &(&1.spell4_id == aura))
    end)
  end

  defp sweep(ctx, class, id) do
    yaw = 0.0
    player = enter_player(ctx.zone, id, class: class, level: 15, position: @pos, yaw: yaw, health: 1_000_000)

    # Supply readiness explicitly while still exercising each cast requirement.
    Application.put_env(:bezgelor_world, :innate_passives, true)

    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 4.0), health: 50_000_000, level: 10)
    view(creature, zone_state(ctx.zone).player_info[player].connection)
    Instance.set_target(ctx.zone, player, creature)

    outcomes =
      for {spell4, n} <- Enum.with_index(kit(class), 1) do
        for {vital, amount} <- @resources, do: Instance.change_vital(ctx.zone, player, vital, amount)
        # The creature fights back: keep the player alive and at full health
        # (the zone sets max health from the class and level on entry).
        :ok = Instance.update_entity(ctx.zone, player, &%{&1 | health: max(&1.max_health, 1)})
        # Keep the creature in front, 4 units away (pulls and leaps move it).
        :ok =
          Instance.update_creature(ctx.zone, creature, fn c ->
            %{c | entity: %{c.entity | position: ahead(@pos, yaw, 4.0)}} |> Map.put(:move, nil)
          end)

        move(ctx.zone, player, @pos, yaw)
        flush_sent()
        prepare_cast(ctx.zone, player, id, spell4, creature, n)

        Instance.cast_spell(ctx.zone, player, %{
          spell4_base_id: spell4.base_spell_id,
          target_id: creature,
          client_cast_id: n
        })

        outcome = await(id, player, spell4, n, System.monotonic_time(:millisecond) + 3_000)

        # Charge-release spells: release after a moment.
        if outcome == :started and CastMethod.of(spell4) == 7 do
          Process.sleep(600)
          Instance.release_spell(ctx.zone, player, spell4.base_spell_id)
        end

        # Its cast time, channel or phases, and the global cooldown.
        Process.sleep(max(spell4.cast_time, spell4.channel_max_time || 0) + 1_600)
        assert_consistent(ctx.zone, grace_ms: 800)
        {spell4.id, spell4.description, outcome}
      end

    not_started = for {id, d, o} <- outcomes, o != :started, do: {id, d, o}
    assert not_started == [], "abilities that didn't start: #{inspect(not_started, pretty: true)}"
    # The creature is alive and was hurt, or dead and consistent.
    c = creature(ctx.zone, creature)
    assert c.entity.health < 50_000_000
    outcomes
  end

  test "Warrior", ctx, do: sweep(ctx, 1, 101)
  test "Engineer", ctx, do: sweep(ctx, 2, 102)
  test "Esper", ctx, do: sweep(ctx, 3, 103)
  test "Medic", ctx, do: sweep(ctx, 4, 104)
  test "Stalker", ctx, do: sweep(ctx, 5, 105)
  test "Spellslinger", ctx, do: sweep(ctx, 7, 107)
end
