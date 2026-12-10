defmodule BezgelorWorld.Combat.BuilderFirstCastTest do
  @moduledoc """
  A builder's first cast from out of combat builds its resource, in a real zone instance.

  Pulse Blast's Volatility ("Add 15 Volatility", Spell4 42148, `Spell.DesignedLinks`) lands only
  in combat (caster prerequisite 903, InCombat). It went off with the blast (1250 ms), before the
  blast's damage spell had hit anything, and the zone marks a player in combat only on its next
  creature tick (up to 250 ms) after a creature takes it on: every first Pulse Blast at a creature
  that had not noticed the Engineer gave 0 Volatility, the follow-ups 15. It now goes off with
  the blast's last hit, and an execution that strikes a hostile unit counts its caster in combat
  (`Spell.Caster`), so the first one builds too; a Pulse Blast at nothing out of combat still
  builds nothing. The other classes' builders don't wait for combat; their first casts are here
  so that stays so.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.Vital
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @engineer 2
  @pulse_blast 26468
  # Resource1: an Engineer's Volatility.
  @volatility 6

  setup do
    packet_log(false)
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp volatility(zone, guid) do
    {:ok, key, _stat, _max} = Vital.resource(@volatility, @engineer)
    Map.get(zone_state(zone).player_info[guid].vitals, key, 0) || 0
  end

  defp in_combat?(zone, guid), do: MapSet.member?(zone_state(zone).players_in_combat, guid)

  test "an Engineer's first Pulse Blast from out of combat builds 15 Volatility", ctx do
    player =
      enter_player(ctx.zone, 1, class: @engineer, position: @pos, yaw: 0.0, health: 1_000_000)

    # 24 m off, unaware of the Engineer: only the blast starts the fight. Its first hits reach
    # 29 m, its last 13 m. The blast is aimed (no target), as a player aims it.
    _creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 24.0), health: 5_000_000)

    Process.sleep(1_000)
    refute in_combat?(ctx.zone, player)
    assert volatility(ctx.zone, player) == 0

    cast(ctx.zone, player, @pulse_blast, 0, 1)

    # The blast goes off at 1250 ms; its damage spell's three hits follow.
    Process.sleep(2_500)
    assert in_combat?(ctx.zone, player)
    assert volatility(ctx.zone, player) == 15
  end

  # A level 15 player of `class` at `@pos` facing a hostile creature 4 m ahead, out of combat
  # with no resource, casts builder `base` once at it. Returns its Resource1 afterwards.
  defp first_cast(ctx, id, class, base) do
    player =
      enter_player(ctx.zone, id,
        class: class,
        level: 15,
        position: @pos,
        yaw: 0.0,
        health: 1_000_000
      )

    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0), health: 5_000_000)
    Instance.set_target(ctx.zone, player, creature)
    {:ok, key, _stat, _max} = Vital.resource(@volatility, class)
    resource = fn -> Map.get(zone_state(ctx.zone).player_info[player].vitals, key, 0) || 0 end

    refute in_combat?(ctx.zone, player)
    assert resource.() == 0

    cast(ctx.zone, player, base, creature, 1)

    eventually(
      fn -> in_combat?(ctx.zone, player) end,
      4_000,
      "the cast never engaged the creature"
    )

    Process.sleep(1_500)
    resource.()
  end

  test "an Engineer's first Flak Cannon from out of combat builds Volatility", ctx do
    assert first_cast(ctx, 3, @engineer, 25_623) > 0
  end

  test "a Warrior's first Relentless Strikes from out of combat builds Kinetic Energy", ctx do
    assert first_cast(ctx, 4, 1, 18_309) > 0
  end

  test "an Esper's first Telekinetic Strike from out of combat builds a Psi Point", ctx do
    assert first_cast(ctx, 5, 3, 19_102) > 0
  end

  test "a Pulse Blast at nothing out of combat builds no Volatility", ctx do
    player = enter_player(ctx.zone, 2, class: @engineer, position: @pos, yaw: 0.0)

    cast(ctx.zone, player, @pulse_blast, 0, 1)
    Process.sleep(2_500)

    refute in_combat?(ctx.zone, player)
    assert volatility(ctx.zone, player) == 0
  end

  for {resource, class} <- [{"Volatility", 2}, {"Psi", 3}] do
    test "only an actual #{resource} gain refreshes the zone's builder decay clock", %{zone: zone} do
      player = enter_player(zone, 1, class: unquote(class), position: @pos)
      cap = zone_state(zone).player_info[player].properties[10]

      before_gain = System.monotonic_time(:millisecond)
      Instance.change_vital(zone, player, @volatility, cap + 1)
      info = zone_state(zone).player_info[player]
      assert info.vitals[@volatility] == cap
      assert info.resource_gained_at >= before_gain

      # Avoid accidentally comparing two events that occurred in the same millisecond.
      {world, instance} = zone
      gain_at = info.resource_gained_at - 1_000

      :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
        put_in(state.player_info[player].resource_gained_at, gain_at)
      end)

      Instance.change_vital(zone, player, @volatility, 1)
      assert zone_state(zone).player_info[player].resource_gained_at == gain_at

      # Lower Dash, then actually refill some of it, without changing Resource1.
      Instance.change_vital(zone, player, Vital.dash(), -100)
      dash = zone_state(zone).player_info[player].vitals[Vital.dash()]
      Instance.change_vital(zone, player, Vital.dash(), 50)
      info = zone_state(zone).player_info[player]
      assert info.vitals[Vital.dash()] > dash
      assert info.resource_gained_at == gain_at
    end
  end
end
