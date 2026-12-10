defmodule BezgelorWorld.Combat.DeathProcsTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.Procs
  alias BezgelorWorld.Zone.{Duels, Instance, PlayerAuras}

  @pos {1000.0, 10.0, 1000.0}
  @stalker_id 1
  @opponent_id 2
  @stealth 46073
  @analyze_base 23183
  @analyze_spell 38803
  @mark 60738
  @reset_effect 231_582

  setup do
    {zone, world_id} = start_zone()

    stalker =
      enter_player(zone, @stalker_id, class: 5, level: 15, position: @pos, health: 1_000_000)

    {:ok, zone: zone, world_id: world_id, stalker: stalker}
  end

  test "Analyze Weakness resets for its caster when the marked creature dies", ctx do
    %{zone: zone, world_id: world_id, stalker: stalker} = ctx
    creature = spawn_creature(world_id, ahead(@pos, 0.0, 2.0), health: 1)

    mark(ctx, creature, fn -> creature(zone, creature) |> Map.get(:auras, %{}) |> Map.values() end)

    assert on_cooldown?(zone, stalker)

    attack(zone, stalker, creature)

    eventually(fn -> creature(zone, creature).ai.state == :dead end)
    eventually(fn -> not on_cooldown?(zone, stalker) end)
  end

  test "Analyze Weakness resets for its caster when the marked player dies", ctx do
    %{zone: zone, stalker: stalker} = ctx
    opponent = enter_pvp_opponent(ctx)

    auras = fn -> Instance.spell_state(zone, opponent).auras end
    mark(ctx, opponent, auras)
    assert on_cooldown?(zone, stalker)

    make_lethal_hit_deterministic(zone, opponent)
    attack(zone, stalker, opponent)

    eventually(fn ->
      match?({:ok, %{dead?: true}}, Instance.death_admin(zone, opponent, :status))
    end)

    refute Enum.any?(auras.(), &marked?(&1, stalker))
    eventually(fn -> not on_cooldown?(zone, stalker) end)
  end

  test "real player death does not dispatch an unrelated death listener", ctx do
    %{zone: zone, stalker: stalker} = ctx
    opponent = enter_pvp_opponent(ctx)
    auras = fn -> raw_auras(zone, opponent) end
    mark(ctx, opponent, auras)
    assert on_cooldown?(zone, stalker)

    # Keep the reset cast observable but make its trigger row unrelated to Analyze Weakness.
    row = Enum.find(auras.(), &marked?(&1, stalker))

    :sys.replace_state(via(zone), fn state ->
      put_in(state.player_info[opponent].auras[row.effect_unique_id].effect_id, 791)
    end)

    assert {:ok, :killed} = Instance.death_admin(zone, opponent, :kill)
    assert on_cooldown?(zone, stalker)
    refute reset_pending?(zone, stalker)
  end

  test "neither a dying holder nor a dead mark owner can cast the reset", ctx do
    %{zone: zone, stalker: stalker} = ctx
    opponent = enter_pvp_opponent(ctx)
    auras = fn -> raw_auras(zone, opponent) end
    mark(ctx, opponent, auras)
    assert on_cooldown?(zone, stalker)

    # Install a self-owned listener to exercise the holder while it is dying,
    # before the zone has installed its death record.
    row = Enum.find(auras.(), &marked?(&1, stalker))

    :sys.replace_state(via(zone), fn state ->
      update_in(state.player_info[stalker], fn info ->
        Map.update(info, :auras, %{row.effect_unique_id => row}, &Map.put(&1, row.effect_unique_id, row))
      end)
    end)

    assert {:ok, :killed} = Instance.death_admin(zone, stalker, :kill)
    assert on_cooldown?(zone, stalker)
    assert Enum.any?(auras.(), &marked?(&1, stalker))

    assert {:ok, :killed} = Instance.death_admin(zone, opponent, :kill)
    assert on_cooldown?(zone, stalker)
    refute reset_pending?(zone, stalker)
  end

  test "a stored player death listener stops at the mark deadline", ctx do
    %{zone: zone, stalker: stalker} = ctx
    opponent = enter_pvp_opponent(ctx)
    auras = fn -> raw_auras(zone, opponent) end
    mark(ctx, opponent, auras)

    row = Enum.find(auras.(), &marked?(&1, stalker))
    held = %{row.effect_unique_id => row}
    living = [player_death_caster_alive?: &(&1 == stalker)]
    dead = [player_death_caster_alive?: fn _caster -> false end]

    assert {_, _, [{^stalker, _}]} =
             Procs.fire(held, :death, opponent, nil, row.expires_at - 1, living)

    assert {^held, [], []} = Procs.fire(held, :death, stalker, nil, row.expires_at - 1, living)
    assert {^held, [], []} = Procs.fire(held, :death, opponent, nil, row.expires_at, living)
    assert {^held, [], []} = Procs.fire(held, :death, opponent, nil, row.expires_at - 1, dead)
  end

  test "winning a duel does not fire the marked player's death proc", ctx do
    %{zone: zone, stalker: stalker} = ctx
    opponent = enter_player(zone, @opponent_id, position: ahead(@pos, 0.0, 2.0))

    Instance.set_target(zone, stalker, opponent)
    Instance.duel(zone, stalker, :initiate)
    assert_receive {:sent, @opponent_id, :server_duel_challenge, _}, 5_000
    Instance.duel(zone, opponent, :accept)
    assert_receive {:sent, @opponent_id, :server_duel_countdown, _}, 5_000

    duel = Duels.duel_of(zone_state(zone).duels, stalker)
    send(GenServer.whereis(via(zone)), {:duel_timer, duel.id, :countdown})
    assert_receive {:sent, @opponent_id, :server_duel_start, _}, 5_000

    auras = fn -> Instance.spell_state(zone, opponent).auras end
    mark(ctx, opponent, auras)
    make_lethal_hit_deterministic(zone, opponent)
    attack(zone, stalker, opponent)

    assert_receive {:sent, @stalker_id, :server_duel_result, _}, 5_000
    assert {:ok, %{dead?: false}} = Instance.death_admin(zone, opponent, :status)
    assert Enum.any?(auras.(), &marked?(&1, stalker))
    assert on_cooldown?(zone, stalker)
  end

  defp enter_pvp_opponent(%{zone: zone, world_id: world_id}) do
    opponent = enter_player(zone, @opponent_id, position: ahead(@pos, 0.0, 2.0), faction: 167)

    Instance.pvp(
      zone,
      {:setup,
       %{
         match_id: world_id,
         map_id: 27,
         world_id: world_id,
         teams: %{@stalker_id => 0, @opponent_id => 1},
         names: %{@stalker_id => "Stalker", @opponent_id => "Opponent"},
         prep_ms: 1_000,
         match_ms: 60_000,
         wave_ms: 60_000
       }}
    )

    Instance.pvp(zone, {:state, :in_progress})

    opponent
  end

  defp make_lethal_hit_deterministic(zone, opponent) do
    # One health and no room to regenerate, with no shield, deflect or glance.
    :ok = Instance.update_entity(zone, opponent, &%{&1 | health: 1, max_health: 1})

    :sys.replace_state(via(zone), fn state ->
      update_in(state.player_info[opponent].properties, fn properties ->
        Map.merge(properties, %{33 => 0.0, 41 => 0.0, 58 => 0.0, 101 => 0.0, 164 => 0.0})
      end)
    end)
  end

  defp via({world_id, instance}), do: Instance.via_tuple(world_id, instance)

  defp attack(zone, stalker, target) do
    Instance.set_target(zone, stalker, target)
    Instance.default_attack(zone, stalker)
  end

  defp mark(%{zone: zone, stalker: stalker}, target, auras) do
    cast(zone, stalker, {:spell4, @stealth})
    eventually(fn -> PlayerAuras.stealthed?(zone_state(zone).player_info[stalker]) end)

    cast(zone, stalker, @analyze_base, target, 2)
    eventually(fn -> Enum.any?(auras.(), &marked?(&1, stalker)) end)
  end

  defp raw_auras(zone, guid) do
    (get_in(zone_state(zone).player_info, [guid, :auras]) || %{}) |> Map.values()
  end

  defp marked?(aura, stalker),
    do: match?(%{spell4_id: @mark, effect_id: @reset_effect, caster_guid: ^stalker}, aura)

  defp reset_pending?(zone, stalker) do
    zone_state(zone).player_info[stalker].caster.pending
    |> Enum.any?(fn {_id, cast} -> cast.spell4.id == 60_139 end)
  end

  defp on_cooldown?(zone, stalker),
    do: Map.has_key?(Instance.spell_state(zone, stalker).cooldowns, @analyze_spell)
end
