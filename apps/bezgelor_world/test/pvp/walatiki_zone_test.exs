defmodule BezgelorWorld.Pvp.WalatikiZoneTest do
  @moduledoc """
  Walatiki Temple's map script in a real zone instance (ScriptCase): two
  players on opposite teams, the match's states as the group finder sends
  them, masks picked up, stolen, dropped and placed, the LuaEvents the client's
  tracker reads (every packet checked by the client oracle), the public event
  that carries the scoreboard, deaths with their stats and notices, the
  respawn wave, the win and the time limit.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerEntityStatUpdateFloat
  alias BezgelorWorld.Scripts.WalatikiTemple

  defmodule Helper do
    @moduledoc "A test-only map script: do things to players by signal."
    use BezgelorWorld.Script, map: 1

    @impl true
    def on_signal(:hurt, {who, amount, source}, _ctx), do: [{:hurt, who, amount, source}]
    def on_signal(_name, _data, _ctx), do: :ok
  end

  @red_cid 1
  @blue_cid 2
  @neutral 3009
  @red_totem 10459
  @blue_totem 10416

  # Walatiki's key points (the instance data).
  @red_totem_pos {574.868835, -524.495239, -40.617622}
  @blue_totem_pos {575.663879, -523.089294, 294.342285}
  @mask_pos {576.031372, -544.336609, 126.536789}
  @far_pos {900.0, -500.0, 900.0}

  setup do
    Application.put_env(:bezgelor_world, :pvp_mask, to_win: 2)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :pvp_mask) end)

    # World 797 itself: the carrier spells last only there (prerequisite 12893,
    # WorldRequirement 109 = 797). A fresh instance id keeps the zone the test's own.
    zone =
      start_zone(
        world_id: 797,
        instance_id: 700_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, WalatikiTemple, nil}, {:map, :all, Helper, nil}]
      )

    red = enter(zone, connection(), id: @red_cid, position: @mask_pos, health: 1000, character: [faction_id: 166])
    blue = enter(zone, connection(), id: @blue_cid, position: @mask_pos, health: 1000, character: [faction_id: 167])
    %{zone: zone, red: red, blue: blue}
  end

  defp setup_message(overrides \\ %{}) do
    Map.merge(
      %{
        match_id: 99,
        map_id: 27,
        world_id: 797,
        teams: %{@red_cid => 0, @blue_cid => 1},
        names: %{@red_cid => "Red", @blue_cid => "Blue"},
        state: :initialized,
        prep_ms: 1_000,
        match_ms: 60_000,
        wave_ms: 400
      },
      overrides
    )
  end

  defp begin_match(zone, overrides \\ %{}) do
    Instance.pvp(zone, {:setup, setup_message(overrides)})
    Instance.pvp(zone, {:state, :preparation})
    Instance.pvp(zone, {:state, :in_progress})
    eventually(fn -> creatures_of(zone, @neutral, @mask_pos, 50.0) != [] end, 3_000) || flunk("no neutral mask")
  end

  # (The masks and totems take their Creature2 activateSpellCastTime, 3 s: what follows waits for it.)
  defp activate(zone, player, creature_id, position) do
    [c | _] = creatures_of(zone, creature_id, position, 50.0)
    Instance.activate_unit(zone, player, c.entity.guid)
    c.entity.guid
  end

  # The map script's mask (found by module: the list's name may be the module's full name).
  defp mask_state(zone) do
    %{id: id} = Enum.find(script_list(zone), &(&1.module == WalatikiTemple))
    {:ok, state} = Instance.scripts(zone, {:state, id})
    state.mask
  end

  defp carried(zone, guid), do: Map.get(mask_state(zone).carrying, guid)

  defp has_aura?(zone, guid, spell4_id) do
    case Instance.spell_state(zone, guid) do
      %{auras: auras} -> Enum.any?(auras, fn a -> (a[:spell4_id] || a["spell4_id"]) == spell4_id end)
      _ -> false
    end
  end

  defp move(zone, player, position), do: Instance.player_moved(zone, player, position, {0.0, 0.0, 0.0})

  defp hurt(zone, who, amount, source), do: trigger(zone, "Helper", :on_signal, [:hurt, {who, amount, source}])

  # Steal the other team's mask at its totem and place it at the player's own.
  defp steal_and_place(zone, player, own_totem, own_pos, enemy_totem, enemy_pos) do
    move(zone, player, enemy_pos)
    activate(zone, player, enemy_totem, enemy_pos)
    assert eventually(fn -> match?({:stolen, _, _}, carried(zone, player)) end, 6_000)
    move(zone, player, own_pos)
    activate(zone, player, own_totem, own_pos)
    assert eventually(fn -> carried(zone, player) == nil end, 6_000)
  end

  # Opcode and LuaEvent id of every LuaEvent among the packets.
  defp lua_ids(packets) do
    for {:server_quest_lua_event, <<b0, b1, _::binary>>} <- packets, do: b0 + ((b1 &&& 0x3F) <<< 8)
  end

  defp sub_objective(zone, id), do: public_events(zone)[366].objective_states |> Enum.find(&(&1.id == id))

  defp objective_count(zone, objective) do
    public_events(zone)[217].objective_states |> Enum.find(&(&1.id == objective)) |> Map.fetch!(:count)
  end

  describe "joining a match" do
    test "members take their team: a temporary faction for everyone, the info lists them", %{zone: zone, red: red, blue: blue} do
      Instance.pvp(zone, {:setup, setup_message()})
      assert eventually(fn -> match?(%{members: [_, _]}, Instance.pvp_info(zone)) end, 3_000)
      info = Instance.pvp_info(zone)
      assert info.state == :initialized
      assert Enum.sort(Enum.map(info.members, &{&1.character_id, &1.team})) == [{1, 0}, {2, 1}]

      factions =
        for {:server_entity_faction, <<unit::little-32, b4, b5, _::binary>>} <- collect_packets(300),
            do: {unit, b4 + ((b5 &&& 0x3F) <<< 8)}

      assert {red, 391} in factions
      assert {blue, 392} in factions
    end

    test "the map's public event starts and both players are in it", %{zone: zone} do
      Instance.pvp(zone, {:setup, setup_message()})
      assert eventually(fn -> public_events(zone)[217] end, 3_000)
      event = public_events(zone)[217]
      assert event.members == 2
      # Red 775 and Blue 776, five masks each
      assert Enum.map(event.objective_states, & &1.required) |> Enum.sort() == [5, 5]
    end

    test "the sub event 366 shows Prepare for Battle in the countdown, then the fight objective", %{zone: zone} do
      Instance.pvp(zone, {:setup, setup_message()})
      assert eventually(fn -> public_events(zone)[217] && public_events(zone)[366] end, 3_000)

      Instance.pvp(zone, {:state, :preparation})
      assert eventually(fn -> match?(%{status: :active}, sub_objective(zone, 1392)) end, 3_000)
      assert %{status: :inactive} = sub_objective(zone, 1383)

      Instance.pvp(zone, {:state, :in_progress})
      assert eventually(fn -> match?(%{status: :active}, sub_objective(zone, 1383)) end, 3_000)
      assert eventually(fn -> match?(%{status: :succeeded}, sub_objective(zone, 1392)) end, 3_000)

      Instance.pvp(zone, {:finish, 0, :completed})
      assert eventually(fn -> public_events(zone)[366].status in [:success, :failure] end, 3_000)
    end

    test "the two totems stand at their bases", %{zone: zone} do
      Instance.pvp(zone, {:setup, setup_message()})
      assert eventually(fn -> creatures_of(zone, @red_totem, @red_totem_pos, 20.0) != [] end, 3_000)
      assert creatures_of(zone, @blue_totem, @blue_totem_pos, 20.0) != []
    end

    test "a stranger who is not in the match gets no team", %{zone: zone} do
      Instance.pvp(zone, {:setup, setup_message()})
      stranger = enter(zone, connection(), id: 77, position: @mask_pos)
      assert eventually(fn -> Instance.pvp_info(zone) end, 3_000)
      refute Enum.any?(Instance.pvp_info(zone).members, &(&1.guid == stranger))
    end
  end

  describe "capture the mask" do
    test "nothing appears before the gates open", %{zone: zone} do
      Instance.pvp(zone, {:setup, setup_message()})
      Instance.pvp(zone, {:state, :preparation})
      assert eventually(fn -> public_events(zone)[217] end, 3_000)
      assert Instance.pvp_info(zone).state == :preparation
      assert creatures_of(zone, @neutral, @mask_pos, 50.0) == []
    end

    test "the first neutral mask appears when the match starts, and the client is told (FlagSpawned, event 54)", %{zone: zone} do
      begin_match(zone)
      assert 54 in lua_ids(collect_packets(500))
    end

    test "a neutral mask is picked up, carried to the team's totem and placed: the score moves", %{zone: zone, red: red} do
      begin_match(zone)
      activate(zone, red, @neutral, @mask_pos)
      assert eventually(fn -> carried(zone, red) end, 6_000)
      assert creatures_of(zone, @neutral, @mask_pos, 50.0) == []
      # the carrier spell (Sprint and Dash disabled) is on the player
      assert eventually(fn -> has_aura?(zone, red, 39_857) end, 6_000)

      move(zone, red, @red_totem_pos)
      activate(zone, red, @red_totem, @red_totem_pos)
      assert eventually(fn -> mask_state(zone).score == %{0 => 1, 1 => 0} end, 6_000)
      assert eventually(fn -> objective_count(zone, 775) == 1 end, 3_000)
      assert objective_count(zone, 776) == 0
      assert carried(zone, red) == nil
      # scoring takes the carrier spell off
      assert eventually(fn -> not has_aura?(zone, red, 39_857) end, 3_000)

      # collected (55) and socketed (56) reached the match
      assert [55, 56] -- lua_ids(collect_packets(500)) == []
      assert Instance.pvp_info(zone).stats[@red_cid].objectives == 1
      # (the admin page reads the same numbers)
      assert %{count: 1, required: 5} = Enum.find(Instance.pvp_info(zone).objectives, &(&1.id == 775))
    end

    test "a player too far from the mask cannot pick it up", %{zone: zone, red: red} do
      begin_match(zone)
      move(zone, red, @far_pos)
      [c | _] = creatures_of(zone, @neutral, @mask_pos, 50.0)
      Instance.activate_unit(zone, red, c.entity.guid)
      Process.sleep(200)
      assert carried(zone, red) == nil
    end

    test "the enemy totem's mask is stolen, carried home and placed; the owner's mask comes back", %{zone: zone, blue: blue} do
      begin_match(zone)
      move(zone, blue, @red_totem_pos)
      activate(zone, blue, @red_totem, @red_totem_pos)
      assert eventually(fn -> carried(zone, blue) == {:stolen, 0, 1} end, 6_000)
      assert mask_state(zone).owner_state[0] == {:carried, blue, 1}
      assert Instance.pvp_info(zone).stats[@blue_cid].custom_1 == 1

      move(zone, blue, @blue_totem_pos)
      activate(zone, blue, @blue_totem, @blue_totem_pos)
      assert eventually(fn -> mask_state(zone).score[1] == 1 end, 6_000)
      assert mask_state(zone).owner_state[0] == :home
      assert eventually(fn -> objective_count(zone, 776) == 1 end, 3_000)
    end

    test "a carrier who is killed drops the mask where they fell; the other team can take it", %{zone: zone, red: red, blue: blue} do
      begin_match(zone)
      activate(zone, blue, @neutral, @mask_pos)
      assert eventually(fn -> carried(zone, blue) end, 6_000)
      fell = {600.0, -540.0, 150.0}
      move(zone, blue, fell)
      _ = collect_packets(200)

      hurt(zone, blue, 5_000, red)
      assert eventually(fn -> creatures_of(zone, @neutral, fell, 30.0) != [] end, 3_000)
      assert carried(zone, blue) == nil
      # FlagDropped (57) went to the match
      assert 57 in lua_ids(collect_packets(300))

      move(zone, red, fell)
      activate(zone, red, @neutral, fell)
      assert eventually(fn -> carried(zone, red) == {:neutral, 0} end, 6_000)
    end

    test "a carrier who leaves the zone drops the mask too", %{zone: zone, red: red} do
      begin_match(zone)
      activate(zone, red, @neutral, @mask_pos)
      assert eventually(fn -> carried(zone, red) end, 6_000)
      Instance.leave(zone, red)
      assert eventually(fn -> match?({:ground, _, _}, mask_state(zone).neutral) end, 3_000)
    end

    test "the first team to the target wins: the event ends with the scoreboard and the finder hears the winner", %{zone: zone, red: red} do
      begin_match(zone)
      steal_and_place(zone, red, @red_totem, @red_totem_pos, @blue_totem, @blue_totem_pos)
      assert mask_state(zone).winner == nil
      steal_and_place(zone, red, @red_totem, @red_totem_pos, @blue_totem, @blue_totem_pos)

      assert eventually(fn -> mask_state(zone).winner == 0 end, 3_000)
      assert_action(zone, {:match, :finish, {:pvp, 0, :completed}})
      # the group finder answers with the finish; the script ends the public event (the scoreboard)
      Instance.pvp(zone, {:finish, 0, :completed})
      assert eventually(fn -> public_events(zone)[217].status == :success end, 3_000)
      assert :server_public_event_end in Enum.map(collect_packets(500), &elem(&1, 0))
    end
  end

  describe "the end" do
    test "the finish message ends the event, stops the fighting and reports the stats", %{zone: zone} do
      begin_match(zone)
      Instance.pvp(zone, {:finish, 1, :completed})
      assert eventually(fn -> Instance.pvp_info(zone).state == :finished end, 3_000)
      assert eventually(fn -> public_events(zone)[217].status in [:success, :failure] end, 3_000)
      assert Instance.pvp_info(zone).finished == {1, :completed}
      assert :server_public_event_end in Enum.map(collect_packets(500), &elem(&1, 0))
    end

    test "at the time limit the masks decide: level is a draw", %{zone: zone} do
      begin_match(zone)
      Instance.pvp(zone, {:time_expired})
      assert_action(zone, {:match, :finish, {:pvp, :draw, :time_expired}})
    end

    test "at the time limit the team with more masks wins", %{zone: zone, blue: blue} do
      begin_match(zone)
      steal_and_place(zone, blue, @blue_totem, @blue_totem_pos, @red_totem, @red_totem_pos)
      Instance.pvp(zone, {:time_expired})
      assert_action(zone, {:match, :finish, {:pvp, 1, :time_expired}})
    end

    test "after the end masks do nothing", %{zone: zone, red: red} do
      begin_match(zone)
      Instance.pvp(zone, {:finish, 0, :forfeit})
      assert eventually(fn -> Instance.pvp_info(zone).state == :finished end, 3_000)
      activate(zone, red, @neutral, @mask_pos)
      Process.sleep(200)
      assert carried(zone, red) == nil
    end
  end

  describe "combat" do
    test "a kill: stats, the death notice to the match, the wave brings the dead back at their start", %{zone: zone, red: red, blue: blue} do
      begin_match(zone)
      _ = collect_packets(200)

      # Set a known, partial Focus balance and disable both recovery rates so
      # only the wave can fill it and send the full-Focus stat update.
      :sys.replace_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), fn state ->
        state
        |> update_in([:player_info, blue, :properties], &Map.merge(&1, %{5 => 800.0, 107 => 0.0, 108 => 0.0}))
        |> put_in([:player_info, blue, :vitals, 15], 100.0)
      end)

      hurt(zone, blue, 5_000, red)

      assert eventually(fn -> Instance.pvp_info(zone).stats[@blue_cid].deaths == 1 end, 3_000)
      stats = Instance.pvp_info(zone).stats
      assert stats[@red_cid].kills == 1
      assert stats[@red_cid].kill_streak == 1

      # The wave (400 ms in this test) brings Blue back with full health and
      # Focus, then sends them to their start.
      assert eventually(fn -> match?({:ok, %{health: h, max_health: h}} when h > 0, Instance.get_entity(zone, blue)) end, 4_000)
      assert Instance.spell_state(zone, blue).vitals[15] == 800.0

      full_focus = ClientOracle.encode(ServerEntityStatUpdateFloat, %ServerEntityStatUpdateFloat{unit_id: blue, stat: 1, value: 800.0})
      packets = collect_packets(300)
      assert :server_matching_pvp_kill_notification in Enum.map(packets, &elem(&1, 0))
      assert {:server_entity_stat_update_float, full_focus} in packets

      receive do
        {:teleport_to, %{position: {_, _, z}, source: :pvp}} -> assert z > 250.0
      after
        2_000 -> flunk("no teleport to the Blue start")
      end
    end

    test "a streak counts kills without a death in between; a death ends it", %{zone: zone, red: red, blue: blue} do
      begin_match(zone, %{wave_ms: 100_000})
      hurt(zone, blue, 5_000, red)
      assert eventually(fn -> Instance.pvp_info(zone).stats[@red_cid].kills == 1 end, 3_000)
      assert Instance.pvp_info(zone).stats[@red_cid].kill_streak == 1
      assert Instance.pvp_info(zone).stats[@blue_cid].deaths == 1
    end

    test "the dead come back when the match ends, not stuck for the close timer", %{zone: zone, red: red, blue: blue} do
      begin_match(zone, %{wave_ms: 100_000})
      hurt(zone, blue, 5_000, red)
      assert eventually(fn -> Instance.pvp_info(zone).stats[@blue_cid].deaths == 1 end, 3_000)
      assert match?({:ok, %{health: 0}}, Instance.get_entity(zone, blue))
      Instance.pvp(zone, {:finish, 0, :completed})
      assert eventually(fn -> match?({:ok, %{health: h}} when h > 0, Instance.get_entity(zone, blue)) end, 3_000)
    end

    test "deaths in the preparation count for nothing", %{zone: zone, red: red, blue: blue} do
      Instance.pvp(zone, {:setup, setup_message()})
      Instance.pvp(zone, {:state, :preparation})
      assert eventually(fn -> Instance.pvp_info(zone) end, 3_000)
      hurt(zone, blue, 5_000, red)
      Process.sleep(200)
      assert Instance.pvp_info(zone).stats[@red_cid].kills == 0
    end
  end
end
