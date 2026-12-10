defmodule BezgelorWorld.Pvp.CombatStateZoneTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.{CreatureCombat, PlayerResources}

  defmodule Hit do
    use BezgelorWorld.Script, map: 1

    @impl true
    def on_signal(:hurt, {victim, attacker, amount}, _ctx),
      do: [{:hurt, victim, amount, attacker}]
  end

  @combat_casts [58_586, 33_272]
  @phantasmal_armor 32_823
  @pistol_shot 435
  @ignite 34_756

  test "enemy health damage admits Spectral Form and Fixation in battleground combat" do
    zone = start_zone(scripts: [{:map, :all, Hit, nil}])
    esper = enter(zone, connection(), id: 1, character: [class: 3, level: 20, faction_id: 166])
    enemy = enter(zone, connection(), id: 2, character: [faction_id: 167])
    teammate = enter(zone, connection(), id: 3, character: [faction_id: 166])

    set_up_match(zone)

    Instance.pvp(zone, {:state, :preparation})
    hit(zone, esper, enemy)
    assert combatants(zone) == MapSet.new()

    Instance.pvp(zone, {:state, :in_progress})
    hit(zone, esper, teammate)
    hit(zone, esper, enemy, 0)
    assert combatants(zone) == MapSet.new()

    for spell <- @combat_casts do
      assert %{prerequisiteIdCasterCast: 903} = Store.get_spell4_casting(spell)
      cast(zone, esper, spell)
      assert refused_cast() == {spell, 0x97}
    end

    hit(zone, esper, enemy)
    assert combatants(zone) == MapSet.new([esper, enemy])

    for spell <- @combat_casts do
      cast(zone, esper, spell)
      await_spell_start(spell)
    end

    expired_at = System.monotonic_time(:millisecond) - CreatureCombat.threat_timeout_ms() - 1

    :sys.replace_state(via(zone), fn state ->
      state
      |> put_in([:player_info, esper, :last_pvp_hit_at], expired_at)
      |> put_in([:player_info, enemy, :last_pvp_hit_at], expired_at)
    end)

    assert eventually(fn -> combatants(zone) == MapSet.new() end, 2_000)
  end

  for pool <- [:absorb, :shield] do
    test "fully #{pool}-absorbed hits start and refresh PvP combat without health damage" do
      pool = unquote(pool)
      zone = start_zone()

      esper =
        enter(zone, connection(),
          id: 1,
          luck: false,
          position: {3.0, 0.0, 0.0},
          character: [class: 3, level: 20, faction_id: 166]
        )

      enemy = enter(zone, connection(), id: 2, character: [class: 7, faction_id: 167])
      :ok = disable_multi_hit_for_shield(zone, enemy, pool)
      set_up_match(zone)
      establish_pool(zone, esper, pool)
      Instance.pvp(zone, {:state, :in_progress})
      assert combatants(zone) == MapSet.new()

      {:ok, %{health: health}} = Instance.get_entity(zone, esper)

      first_hit_at = fully_absorbed_shot(zone, esper, enemy, pool)
      assert combatants(zone) == MapSet.new([esper, enemy])
      assert last_hit_at(zone, enemy) == first_hit_at

      second_hit_at = fully_absorbed_shot(zone, esper, enemy, pool)
      assert second_hit_at > first_hit_at
      assert last_hit_at(zone, enemy) == second_hit_at

      assert_no_health_damage(zone, esper, health)

      for spell <- @combat_casts do
        cast(zone, esper, spell)
        await_spell_start(spell)
      end
    end
  end

  test "fully absorbed Ignite ticks start and refresh combat without health damage" do
    zone = start_zone()

    esper =
      enter(zone, connection(),
        id: 1,
        luck: false,
        position: {0.0, 0.0, -3.0},
        character: [class: 3, level: 20, faction_id: 166]
      )

    enemy = enter(zone, connection(), id: 2, character: [class: 7, level: 4, faction_id: 167])
    set_up_match(zone)
    establish_pool(zone, esper, :absorb)
    Instance.pvp(zone, {:state, :in_progress})
    assert combatants(zone) == MapSet.new()

    {:ok, %{health: health}} = Instance.get_entity(zone, esper)
    initial_absorb = pool_left(zone, esper, :absorb)
    cast(zone, enemy, @ignite, esper)

    # Ignite's base cast proxies its DoT. Only the ticks do damage here.
    first_tick_at = wait_for_pool_spend(zone, esper, :absorb, initial_absorb)
    assert combatants(zone) == MapSet.new([esper, enemy])
    assert last_hit_at(zone, enemy) == first_tick_at

    remaining = pool_left(zone, esper, :absorb)
    second_tick_at = wait_for_pool_spend(zone, esper, :absorb, remaining)
    assert second_tick_at > first_tick_at
    assert last_hit_at(zone, enemy) == second_tick_at
    assert_no_health_damage(zone, esper, health)

    for spell <- @combat_casts do
      cast(zone, esper, spell)
      await_spell_start(spell)
    end
  end

  defp set_up_match(zone) do
    Instance.pvp(zone, {
      :setup,
      %{
        match_id: 61,
        map_id: 27,
        world_id: 797,
        teams: %{1 => 0, 2 => 1, 3 => 0},
        names: %{1 => "Esper", 2 => "Enemy", 3 => "Teammate"},
        prep_ms: 1_000,
        match_ms: 60_000,
        wave_ms: 30_000
      }
    })
  end

  defp hit(zone, victim, attacker, amount \\ 10),
    do: trigger(zone, "Hit", :on_signal, [:hurt, {victim, attacker, amount}])

  defp combatants(zone), do: zone_state(zone).players_in_combat
  defp zone_state(zone), do: :sys.get_state(via(zone))
  defp via({world, instance}), do: Instance.via_tuple(world, instance)

  defp cast(zone, caster, spell, target \\ nil) do
    Instance.cast_spell(zone, caster, %{
      spell4_id: spell,
      target_id: target || caster,
      client_cast_id: spell
    })
  end

  defp fully_absorbed_shot(zone, esper, enemy, pool) do
    before = pool_left(zone, esper, pool)
    cast(zone, enemy, @pistol_shot, esper)
    wait_for_pool_spend(zone, esper, pool, before)
  end

  defp wait_for_pool_spend(zone, esper, pool, before) do
    assert eventually(
             fn ->
               left = pool_left(zone, esper, pool)
               left > 0 and left < before
             end,
             4_000
           )

    last_hit_at(zone, esper)
  end

  defp last_hit_at(zone, guid), do: zone_state(zone).player_info[guid].last_pvp_hit_at

  defp assert_no_health_damage(zone, esper, health) do
    assert {:ok, %{health: ^health}} = Instance.get_entity(zone, esper)
    assert %{stats: %{1 => %{damage_received: 0}, 2 => %{damage: 0}}} = Instance.pvp_info(zone)
    assert zone_state(zone).pvp.damaged_by == %{}
  end

  defp disable_multi_hit_for_shield(zone, enemy, :shield) do
    # Multi-Hit bypasses shields. Zero its rating and base chance for this fixture.
    Instance.update_entity(zone, enemy, fn entity ->
      properties = Map.merge(Map.get(entity, :properties) || %{}, %{29 => 0.0, 154 => 0.0})
      Map.put(entity, :properties, properties)
    end)
  end

  defp disable_multi_hit_for_shield(_zone, _enemy, :absorb), do: :ok

  defp establish_pool(zone, esper, :absorb) do
    cast(zone, esper, @phantasmal_armor)
    assert eventually(fn -> pool_left(zone, esper, :absorb) > 0 end, 2_000)
  end

  defp establish_pool(zone, esper, :shield) do
    # ShieldCapacityMax (41) and ShieldMitigationMax (175), to absorb a whole hit.
    :sys.replace_state(via(zone), fn state ->
      update_in(state.player_info[esper], fn info ->
        %{info | properties: Map.merge(info.properties, %{41 => 5_000, 175 => 1.0})}
        |> Map.put(:shield, 5_000)
      end)
    end)
  end

  defp pool_left(zone, esper, :absorb) do
    PlayerResources.absorb_left(
      zone_state(zone).player_info[esper],
      System.monotonic_time(:millisecond)
    )
  end

  defp pool_left(zone, esper, :shield),
    do: PlayerResources.shield(zone_state(zone).player_info[esper])

  defp refused_cast do
    <<_cast_id::little-32, bits::binary>> = await_packet(:server_spell_cast_result)
    {:ok, spell, reader} = PacketReader.read_bits(PacketReader.new(bits), 18)
    {:ok, result, _reader} = PacketReader.read_bits(reader, 9)
    {spell, result}
  end
end
