defmodule BezgelorWorld.Spell.AssassinateChargeRefillTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Ability.{Loadout, Persistence}
  alias BezgelorWorld.AmpWire
  alias BezgelorWorld.Spell.{Caster, Charges}
  alias BezgelorWorld.Zone.{Duels, Instance}

  @character_id 77_381
  @opponent_id 77_382
  @position {1000.0, 10.0, 1000.0}
  @assassinate 23_274
  @quick_draw 27_638
  @surge 47_273
  @from_the_grave 57_806
  @from_the_grave_heal 57_807
  @last_stand 41_079
  # The display counts upgrades, while the Spell4 tier index includes the base.
  @tier_8 9
  @tier_7 8

  test "an Assassinate killing blow refills the pool and retires its old recharge timer" do
    {zone, guid} = spellslinger(@tier_8)
    target = target(zone, 1)
    {:ok, spell4} = Store.get_spell4_for_tier(@assassinate, @tier_8)
    {charges, _} = Charges.use(%{}, spell4, System.monotonic_time(:millisecond))
    old_ref = charges[@assassinate].recharge_ref
    :sys.replace_state(via(zone), &put_in(&1.player_info[guid].caster.charges, charges))

    cast(zone, guid, @assassinate, target)
    await_charges(1)
    eventually(fn -> dead?(zone, target) end)
    await_charges(3)
    refute pool(zone, guid)

    wait_for_gcd(zone, guid)
    cast(zone, guid, @assassinate)
    await_charges(2)

    state =
      :sys.replace_state(via(zone), fn state ->
        put_in(
          state.player_info[guid].caster.charges[@assassinate].due_at,
          System.monotonic_time(:millisecond)
        )
      end)

    visit = state.player_info[guid].monitor
    new_ref = pool(zone, guid).recharge_ref
    refute old_ref == new_ref

    # An old message must be ignored even after the replacement timer is due.
    send(GenServer.whereis(via(zone)), {:spell_recharge, guid, @assassinate, visit, old_ref})
    assert %{spent: 1, recharge_ref: ^new_ref} = pool(zone, guid)
    send(GenServer.whereis(via(zone)), {:spell_recharge, guid, @assassinate, visit, new_ref})
    await_charges(3)
    refute pool(zone, guid)
  end

  test "a surged Assassinate killing blow also refills the normal ability's pool" do
    {zone, guid} = spellslinger(@tier_8)
    target = target(zone, 1)
    cast(zone, guid, {:spell4, @surge})

    eventually(fn ->
      Enum.any?(Instance.spell_state(zone, guid).auras, &(&1.spell4_id == 47_439))
    end)

    cast(zone, guid, @assassinate, target)
    await_charges(2)
    await_start([76_937, 76_946])
    eventually(fn -> dead?(zone, target) end)
    await_charges(3)
    refute pool(zone, guid)
  end

  test "a Tier 7 killing blow leaves the charge spent" do
    {zone, guid} = spellslinger(@tier_7)
    target = target(zone, 1)
    cast(zone, guid, @assassinate, target)
    await_charges(2)
    eventually(fn -> dead?(zone, target) end)
    assert_spent(zone, guid)
  end

  test "a Tier 8 nonlethal hit leaves the charge spent" do
    {zone, guid} = spellslinger(@tier_8)
    target = target(zone, 100_000)
    cast(zone, guid, @assassinate, target)
    await_charges(2)
    eventually(fn -> creature(zone, target).entity.health < 100_000 end)
    refute dead?(zone, target)
    assert_spent(zone, guid)
  end

  test "a miss and a kill by another spell do not refill Assassinate" do
    {zone, guid} = spellslinger(@tier_8)
    cast(zone, guid, @assassinate)
    await_charges(2)
    cast_id = await_start([49_058])
    assert_receive {:sent, @character_id, :server_spell_finish, <<^cast_id::little-32>>}, 3_000
    assert %{spent: 1, recharge_ref: ref, due_at: due_at} = pool(zone, guid)

    target = target(zone, 1)
    wait_for_gcd(zone, guid)
    cast(zone, guid, @quick_draw, target)
    eventually(fn -> dead?(zone, target) end)
    assert %{spent: 1, recharge_ref: ^ref, due_at: ^due_at} = pool(zone, guid)
    assert_spent(zone, guid)
  end

  test "an actual player death in PvP refills Assassinate" do
    {zone, guid, opponent} = battleground()

    cast(zone, guid, @assassinate, opponent)
    await_charges(2)

    eventually(fn ->
      match?({:ok, %{dead?: true}}, Instance.death_admin(zone, opponent, :status))
    end)

    await_charges(3)
    refute pool(zone, guid)
  end

  test "From the Grave's delayed PvP death credits and refills the original Assassinate" do
    {zone, guid, opponent} = battleground(3)
    assert %{mode: 2, hold_ms: 250} = arm_delay_death(zone, opponent, @from_the_grave)

    cast(zone, guid, @assassinate, opponent)
    await_charges(2)
    await_start([@from_the_grave_heal], @opponent_id)

    assert_receive {:sent, @character_id, opcode, _}
                   when opcode in [:server_entity_death_state, :server_spell_ability_charges],
                   3_000

    assert opcode == :server_entity_death_state

    eventually(fn ->
      match?({:ok, %{dead?: true}}, Instance.death_admin(zone, opponent, :status))
    end)

    assert Instance.pvp_info(zone).stats[@character_id].kills == 1
    await_charges(3)
    refute pool(zone, guid)
  end

  test "an Assassinate missile already in flight refills charges after its caster dies" do
    {zone, guid, opponent} = battleground(1, 30.0)

    cast(zone, guid, @assassinate, opponent)
    await_charges(2)
    cast_id = await_start([49_067, 49_076])

    assert_receive {:sent, @character_id, :server_spell_go, <<^cast_id::little-32, _::binary>>},
                   3_000

    kill_caster_before_opponent(zone, guid, opponent)
    assert_posthumous_refill(zone, guid, opponent)
  end

  test "a caster who dies during From the Grave still refills charges on the credited kill" do
    {zone, guid, opponent} = battleground(3)
    assert %{mode: 2, hold_ms: 250} = arm_delay_death(zone, opponent, @from_the_grave)

    cast(zone, guid, @assassinate, opponent)
    await_charges(2)
    await_start([@from_the_grave_heal], @opponent_id)

    kill_caster_before_opponent(zone, guid, opponent)
    assert_posthumous_refill(zone, guid, opponent)
  end

  test "Last Stand's death save does not credit a kill or refill Assassinate" do
    {zone, guid, opponent} = battleground(5)
    assert %{mode: 0, hold_ms: 3_000} = arm_delay_death(zone, opponent, @last_stand)

    cast(zone, guid, @assassinate, opponent)
    await_charges(2)

    held_until = eventually(fn -> zone_state(zone).player_info[opponent][:death_held_until] end)
    eventually(fn -> System.monotonic_time(:millisecond) >= held_until end)

    assert {:ok, %{dead?: false}} = Instance.death_admin(zone, opponent, :status)
    assert Instance.pvp_info(zone).stats[@character_id].kills == 0
    assert_spent(zone, guid)
  end

  test "winning a duel leaves the Assassinate charge spent" do
    {zone, guid} = spellslinger(@tier_8)
    opponent = opponent(zone, 166)
    Instance.set_target(zone, guid, opponent)
    Instance.duel(zone, guid, :initiate)
    assert_receive {:sent, @opponent_id, :server_duel_challenge, _}, 3_000
    Instance.duel(zone, opponent, :accept)
    assert_receive {:sent, @opponent_id, :server_duel_countdown, _}, 3_000

    duel = Duels.duel_of(zone_state(zone).duels, guid)
    send(GenServer.whereis(via(zone)), {:duel_timer, duel.id, :countdown})
    assert_receive {:sent, @opponent_id, :server_duel_start, _}, 3_000

    cast(zone, guid, @assassinate, opponent)
    await_charges(2)
    assert_receive {:sent, @character_id, :server_duel_result, _}, 3_000
    assert {:ok, %{dead?: false}} = Instance.death_admin(zone, opponent, :status)
    assert_spent(zone, guid)
  end

  defp spellslinger(tier) do
    {zone, _} = start_zone()
    amps = AmpWire.amp_list(7, [196])

    set = %{
      ActionSets.empty_set()
      | slots: %{0 => @assassinate, 1 => @quick_draw},
        tiers: %{@assassinate => tier},
        amps: amps
    }

    :ok = Persistence.save(@character_id, %{ActionSets.new_state() | sets: %{0 => set}})
    on_exit(fn -> Persistence.reset(@character_id) end)
    guid = enter_player(zone, @character_id, class: 7, level: 50, position: @position)
    assert Loadout.tier(zone_state(zone).player_info[guid].spec, @assassinate) == tier
    {zone, guid}
  end

  defp battleground(class \\ 1, distance \\ 2.0) do
    {{world, _} = zone, guid} = spellslinger(@tier_8)
    opponent = opponent(zone, 167, class, distance)

    Instance.pvp(
      zone,
      {:setup,
       %{
         match_id: world,
         map_id: 27,
         world_id: world,
         teams: %{@character_id => 0, @opponent_id => 1},
         names: %{@character_id => "Spellslinger", @opponent_id => "Opponent"},
         prep_ms: 1_000,
         match_ms: 60_000,
         wave_ms: 60_000
       }}
    )

    Instance.pvp(zone, {:state, :in_progress})

    {zone, guid, opponent}
  end

  defp arm_delay_death(zone, guid, spell4) do
    Instance.cast_spell(zone, guid, %{spell4_id: spell4, target_id: guid, user_initiated: false})

    eventually(fn ->
      zone_state(zone).player_info[guid]
      |> Map.get(:auras, %{})
      |> Map.values()
      |> Enum.find_value(fn
        %{spell4_id: ^spell4, delay_death: delay} -> delay
        _ -> nil
      end)
    end)
  end

  defp kill_caster_before_opponent(zone, guid, opponent) do
    assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
    assert {:ok, %{dead?: true}} = Instance.death_admin(zone, guid, :status)
    assert {:ok, %{dead?: false}} = Instance.death_admin(zone, opponent, :status)
  end

  defp assert_posthumous_refill(zone, guid, opponent) do
    eventually(fn ->
      match?({:ok, %{dead?: true}}, Instance.death_admin(zone, opponent, :status))
    end)

    assert Instance.pvp_info(zone).stats[@character_id].kills == 1
    await_charges(3)
    assert {:ok, %{dead?: true}} = Instance.death_admin(zone, guid, :status)
    refute pool(zone, guid)
  end

  defp opponent(zone, faction, class \\ 1, distance \\ 2.0) do
    guid =
      enter_player(zone, @opponent_id,
        class: class,
        level: 50,
        position: ahead(@position, 0.0, distance),
        faction: faction
      )

    :ok = Instance.update_entity(zone, guid, &%{&1 | health: 1, max_health: 1})

    :sys.replace_state(via(zone), fn state ->
      update_in(
        state.player_info[guid].properties,
        &Map.merge(&1, %{33 => 0.0, 41 => 0.0, 58 => 0.0, 101 => 0.0, 164 => 0.0})
      )
    end)

    guid
  end

  defp target({world, _}, health),
    do: spawn_creature(world, ahead(@position, 0.0, 4.0), health: health)

  defp dead?(zone, target), do: creature(zone, target).ai.state == :dead
  defp via({world, instance}), do: Instance.via_tuple(world, instance)
  defp pool(zone, guid), do: zone_state(zone).player_info[guid].caster.charges[@assassinate]

  defp wait_for_gcd(zone, guid) do
    eventually(fn ->
      case Caster.global_cooldown_until(zone_state(zone).player_info[guid].caster) do
        nil -> true
        deadline -> deadline <= System.monotonic_time(:millisecond)
      end
    end)
  end

  defp await_charges(count) do
    assert_receive {:sent, @character_id, :server_spell_ability_charges, packet}, 3_000
    if decode_charges(packet) != {@assassinate, count}, do: await_charges(count)
  end

  defp assert_spent(zone, guid) do
    refute Enum.any?(collect(100, @character_id), fn
             {:server_spell_ability_charges, packet} ->
               decode_charges(packet) == {@assassinate, 3}

             _ ->
               false
           end)

    assert %{spent: 1} = pool(zone, guid)
  end

  defp decode_charges(packet) do
    assert {:ok, base, reader} = PacketReader.read_bits(PacketReader.new(packet), 18)
    assert {:ok, count, _} = PacketReader.read_uint32(reader)
    {base, count}
  end

  defp await_start(ids, character_id \\ @character_id) do
    assert_receive {:sent, ^character_id, :server_spell_start, packet}, 3_000

    if AmpWire.start_spell(packet) in ids do
      assert {:ok, cast_id, _} = PacketReader.read_uint32(PacketReader.new(packet))
      cast_id
    else
      await_start(ids, character_id)
    end
  end
end
