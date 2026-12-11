defmodule BezgelorWorld.Path.MissionRulesTest do
  @moduledoc """
  The path mission rules (pure, real client tables): how each type is counted
  and how many it needs, and the per-path rules - holdout waves, explorer
  nodes and cartography, scientist scans and datacubes, settler costs,
  bundles, contribution, civil service and public safety.
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorData.Paths, as: PathData
  alias BezgelorWorld.Path.{Explorer, Holdout, Missions, Scientist, Settler}

  defp row(id), do: PathData.mission(id)

  describe "style and needed (client GetNumCompleted / GetNumNeeded)" do
    test "each starter type" do
      cases = [
        # {mission, style, needed}
        {156, :flag, 1},
        {35, :bits, 1},
        {819, :bits, 16},
        {1254, :flag, 1},
        {700, :bits, 3},
        {1977, :count, 4},
        {694, :flag, 1},
        {160, :count, 100},
        {1365, :bits, 6},
        {2136, :count, 15},
        {2138, :bits, 3},
        {3106, :flag, 1},
        {650, :count, 4},
        {191, :count, 85},
        {1980, :count, 10},
        {2121, :bits, 6},
        {2120, :bits, 1},
        {2123, :bits, 3},
        {716, :count, 5}
      ]

      for {id, style, needed} <- cases do
        assert {id, Missions.style(row(id)), Missions.needed_for(row(id))} == {id, style, needed}
      end
    end

    test "advance: counts cap at needed, bits past needed are ignored, flags complete" do
      hub = row(650)
      p = Missions.new(hub)
      p = Missions.advance(p, hub, {:add, 3})
      assert %{objective_flags: 3, completed: false} = p
      assert %{objective_flags: 4, completed: true} = Missions.advance(p, hub, {:add, 3})

      cache = row(2123)
      p = Missions.new(cache)
      p = Missions.advance(p, cache, {:bit, 2})
      p = Missions.advance(p, cache, {:bit, 7})
      assert p.objective_flags == 0b100 and not p.completed

      p =
        cache
        |> then(&Missions.advance(p, &1, {:bit, 0}))
        |> then(&Missions.advance(&1, cache, {:bit, 1}))

      assert p.completed

      holdout = row(156)
      assert %{completed: true} = Missions.advance(Missions.new(holdout), holdout, :complete)
      done = Missions.advance(Missions.new(holdout), holdout, :complete)
      assert Missions.advance(done, holdout, {:add, 1}) == done
    end

    test "GM complete fills what the client counts" do
      assert %{objective_flags: 0b111, completed: true} =
               Missions.complete(Missions.new(row(2123)), row(2123))

      assert %{objective_flags: 100, completed: true} =
               Missions.complete(Missions.new(row(160)), row(160))
    end
  end

  describe "Soldier holdouts" do
    test "the Northern Wilds holdouts have beacons and waves; the last has the boss" do
      plan = PathData.holdout(156)
      assert plan.event == 2 and plan.type == 0
      assert PathData.holdout_for_beacon(hd(plan.beacons)) == 156
      assert Holdout.wave_count(plan) == 4
      assert Holdout.boss_wave?(plan, 3) and not Holdout.boss_wave?(plan, 0)
      assert 15_614 in Holdout.wave_creatures(plan, 3)
      assert length(Holdout.wave_creatures(plan, 0)) == 3

      assert Holdout.timed?(PathData.holdout(34))
      assert Holdout.defend?(PathData.holdout(33))
    end

    test "Northern Wilds 33 and 34 send 3-4 a wave, easy versions first, the boss only in the last (a level-3 player can finish them)" do
      # 33 (Defend, 4 waves): the Scratcher 36429 / 14054 and the Tracker 17547 / 36442 come easy, then hard;
      # Chillfang 17546 in wave 2, the Dagunlord 17545 only in the last. (Stacking every earlier wave sent 7.)
      m33 = PathData.holdout(33)
      assert Enum.map(0..3, &length(Holdout.wave_creatures(m33, &1))) == [3, 3, 4, 4]

      assert Enum.all?(0..1, fn w ->
               Enum.all?(Holdout.wave_creatures(m33, w), &(&1 in [36_429, 17_547]))
             end)

      assert Enum.sort(Holdout.wave_creatures(m33, 2)) == [14_054, 14_055, 17_546, 36_442]
      assert 17_545 in Holdout.wave_creatures(m33, 3) and Holdout.boss_wave?(m33, 3)
      refute Enum.any?(0..2, &(17_545 in Holdout.wave_creatures(m33, &1)))

      # 34 (Timed, 5 waves): Swordsman 14119 / 36507, Gunner 14120 / 36509, Seer 14118 / 36510; no boss.
      m34 = PathData.holdout(34)
      assert Enum.map(0..4, &length(Holdout.wave_creatures(m34, &1))) == [3, 3, 4, 4, 4]
      assert Enum.sort(Holdout.wave_creatures(m34, 0)) == [14_118, 14_119, 14_120]
      assert Enum.sort(Holdout.wave_creatures(m34, 2)) == [36_507, 36_509, 36_510, 47_683]
      # its elites (difficulty 4, no easier version) come last: Sharpshooter 17592, Brute 36512
      assert Enum.sort(Holdout.wave_creatures(m34, 4)) == [17_592, 36_510, 36_512, 47_683]

      # every holdout (all 97): no wave over 4, the boss in the last wave only
      holdouts =
        Application.app_dir(:bezgelor_data, "priv/data/path_mission_targets.json")
        |> File.read!()
        |> Jason.decode!()
        |> Map.fetch!("holdouts")
        |> Map.keys()

      assert length(holdouts) == 97

      for {mission, plan} <- for(m <- holdouts, do: {m, PathData.holdout(String.to_integer(m))}) do
        assert plan, "holdout #{mission}"
        n = Holdout.wave_count(plan)

        assert Enum.all?(0..(n - 1), &(length(Holdout.wave_creatures(plan, &1)) <= 4)),
               "holdout #{mission}"

        for boss <- plan.boss,
            w <- 0..(n - 2)//1,
            do: refute(boss in Holdout.wave_creatures(plan, w), "holdout #{mission}")
      end
    end

    test "each wave of a half starts where the last left off, so no kind that fits is skipped" do
      # 2512 (4 waves, 10 kinds, no boss): its second half has 8 slots and sends 8 different kinds; before, the
      # second wave restarted deep in the list and Creeping Peep 42623 and Creeping Crawler 42624 (both in its
      # waves) never came
      kinds = fn m, ws ->
        ws |> Enum.flat_map(&Holdout.wave_creatures(PathData.holdout(m), &1)) |> MapSet.new()
      end

      assert MapSet.size(kinds.(2512, 2..3)) == 8
      assert 42_623 in kinds.(2512, 0..3) and 42_624 in kinds.(2512, 0..3)
      assert 32_066 in kinds.(1766, 0..2), "Scarhide Sureshot"
      assert 37_530 in kinds.(663, 0..2), "Groundswell Burrow Demolitionist"
    end

    test "a kind whose versions are all difficulty 4 or more still comes, last, at its easiest" do
      kinds = fn m ->
        0..(Holdout.wave_count(PathData.holdout(m)) - 1)
        |> Enum.flat_map(&Holdout.wave_creatures(PathData.holdout(m), &1))
      end

      # Algoroc 256: Crowe Sharpshooter 37298 and Crowe Ex-Soldier 37299; 675: Dominion Captain 37572
      assert 37_298 in kinds.(256) and 37_299 in kinds.(256)
      assert 37_572 in kinds.(675)
      # they come in the last wave, not the first
      plan = PathData.holdout(256)
      assert 37_298 in Holdout.wave_creatures(plan, Holdout.wave_count(plan) - 1)
      refute 37_298 in Holdout.wave_creatures(plan, 0)
    end

    test "Algoroc 256: a Soldier already in the holdout who presses the beacon again gets its status (nothing answered)" do
      plan = PathData.holdout(256)

      running = %{
        plan: plan,
        participants: MapSet.new([7]),
        wave: 1,
        mode: :active,
        started_at: 0,
        next_wave_at: 30_000,
        done: false
      }

      ctx =
        BezgelorWorld.Script.Context.new(
          %{zone_id: 51, instance_id: 0},
          {:path_holdout, 256},
          nil,
          running,
          %{beacon: 99},
          %{},
          10_000
        )

      assert [
               {:packet, 7,
                %BezgelorProtocol.Packets.World.ServerPathSoldierHoldoutStatus{
                  path_soldier_event_id: 26,
                  wave_index: 1
                }}
             ] =
               BezgelorWorld.Scripts.PathHoldout.on_signal({:join, 7}, nil, ctx)

      assert BezgelorWorld.Scripts.PathHoldout.on_signal({:join, 7}, nil, %{
               ctx
               | state: %{running | done: true}
             }) == :ok
    end

    test "waves appear on a ring around the holdout" do
      for {x, _y, z} <- Holdout.positions({100.0, 5.0, 100.0}, 1, 4) do
        assert_in_delta :math.sqrt((x - 100) * (x - 100) + (z - 100) * (z - 100)), 20.0, 0.01
      end
    end

    # Their creatures are tagged "m430", "m432", ... in lower case, which was not read
    # (reports 382, 482, 572 among others); 2513's are designed.
    test "the holdouts that had no creatures have attackers in every wave" do
      for mission <- [430, 432, 663, 666, 806, 2513] do
        plan = PathData.holdout(mission)

        for wave <- 0..(Holdout.wave_count(plan) - 1) do
          assert Holdout.wave_creatures(plan, wave) != [],
                 "holdout #{mission} wave #{wave} is empty"
        end
      end

      assert 16_913 in Holdout.wave_creatures(PathData.holdout(432), 2)
      # Defend the XAS Fuel Supply defends its fuel tank, which never attacks.
      assert PathData.holdout(430).defend == [16_908]
      # Death from Below!'s drill is no foe.
      refute 22_414 in Holdout.wave_creatures(PathData.holdout(663), 0)
    end

    # The East Wall's only upper-case creature is the Exile militia beside the player; the
    # attackers are tagged "m662" (report 572).
    test "The East Wall sends the Dominion assault, not the militia" do
      plan = PathData.holdout(662)
      creatures = Enum.flat_map(0..2, &Holdout.wave_creatures(plan, &1))
      assert 19_223 in creatures
      refute 18_960 in creatures or 21_050 in creatures
    end

    test "every starter holdout has a plan" do
      for episode <- [8, 226, 40, 256, 13, 253, 233, 15],
          m <-
            PathData.episode_missions(episode, nil) ++
              PathData.episode_missions(episode, 167) ++ PathData.episode_missions(episode, 166),
          m.pathMissionTypeEnum == 0,
          uniq: true do
        plan = PathData.holdout(m.id)
        assert plan, "holdout #{m.id} has no plan"
        assert Holdout.wave_count(plan) > 0
      end
    end
  end

  describe "Soldier beacons and SWAT tools" do
    test "every non-holdout Soldier mission's beacon leads to it; SWAT 3181 has the EMP-athizer" do
      assert PathData.soldier_mission_for_beacon(53_559) == 3181
      assert %{type: 7, beacons: [53_559], spell: 58_012} = PathData.soldier_mission(3181)
      # A holdout beacon is not a "soldier mission" beacon (Scripts.PathHoldout has those).
      assert PathData.soldier_mission_for_beacon(12_508) == nil
      # Assassinate / Demolition / Rescue have beacons too.
      assert PathData.soldier_mission_for_beacon(18_988) == 669
    end

    test "start sets the started flag only; only SWAT missions have a tool" do
      progress = Missions.new(row(3181))
      refute Missions.started?(progress)
      started = Missions.advance(progress, row(3181), :start)
      assert Missions.started?(started)
      assert %{objective_flags: 0, completed: false} = started
      assert Missions.tool_spell(row(3181)) == 58_012
      assert Missions.tool_spell(row(716)) == 28_097
      # Demolition 665's tagged spell is the explosion, not a tool
      assert Missions.tool_spell(row(665)) == nil
    end

    test "a beacon mission waits for its beacon; holdouts and other paths don't" do
      progress = Missions.new(row(3181))
      assert Missions.awaits_beacon?(row(3181), progress)
      refute Missions.awaits_beacon?(row(3181), Missions.advance(progress, row(3181), :start))
      refute Missions.awaits_beacon?(row(156), Missions.new(row(156)))
      refute Missions.awaits_beacon?(row(35), Missions.new(row(35)))
    end
  end

  describe "Explorer" do
    test "a vista's node, reached within its radius" do
      vista = row(35)
      assert [{0, %{position: {x, y, z}, radius: r}}] = Explorer.nodes(vista)
      assert Explorer.reached(vista, Missions.new(vista), {x + r + 5, y, z}) == [0]
      assert Explorer.reached(vista, Missions.new(vista), {x + r + 40, y, z}) == []
      done = %{Missions.new(vista) | objective_flags: 1}
      assert Explorer.reached(vista, done, {x, y, z}) == []
    end

    test "cartography completes after three quarters of the subzones" do
      carto = row(1254)
      subzones = Explorer.subzones(carto)
      assert length(subzones) >= 4

      {p, steps} =
        Enum.reduce(subzones, {Missions.new(carto), []}, fn zone, {p, steps} ->
          case Explorer.explore_step(carto, p, zone) do
            {:flags, f} -> {%{p | objective_flags: f}, [:flags | steps]}
            :complete -> {p, [:complete | steps]}
            nil -> {p, steps}
          end
        end)

      assert :complete in steps
      assert p.objective_flags > 0
    end

    # PathExplorerScavengerClue's type: 0 names a creature that carries the piece ("This piece of the relic
    # was last seen in the possession of a Deadstar Marauder", clue 4, target group 4450), 1 an object to
    # open ("encased in ice on the northern side of Coldwater Gulch", clue 5, creature 19189, which has an
    # activate spell), 2 a place to dig. Of the clues' creatures, none of type 0's 91 has an activate spell
    # and 48 of type 1's 49 do. Read the other way round, no clue was ever solved on production.
    test "a clue of type 0 is solved by a kill, type 1 by an activation, type 2 by a dig" do
      assert Explorer.clue_kind(PathData.row(:scavenger_clue, 4)) == :kill
      assert Explorer.clue_kind(PathData.row(:scavenger_clue, 5)) == :activate
      assert Explorer.clue_kind(%{explorerScavengerClueTypeEnum: 2}) == :dig
    end

    test "scavenger hunt clues and kinds" do
      hunt = row(700)
      clues = Explorer.clues(hunt)
      assert length(clues) == 3

      assert Enum.all?(clues, fn {_, clue} ->
               Explorer.clue_kind(clue) in [:activate, :kill, :dig]
             end)
    end
  end

  describe "Scientist" do
    test "a scan is worth 20%, checklist kinds a bit each" do
      scan = row(160)
      assert Scientist.scan_step(scan, Missions.new(scan), 15_888) == {:add, 20}
      assert Scientist.scan_step(scan, Missions.new(scan), 1) == nil
      assert Scientist.scan_buff(scan) == 26_247

      checklist = row(1365)
      [target | _] = Scientist.targets(checklist)
      p = %{Missions.new(checklist) | objective_flags: 0b1}
      assert Scientist.scan_step(checklist, p, target) == {:bit, 1}
    end

    test "datacube discovery counts the zone's datacubes held by creatures" do
      cubes = Scientist.zone_datacubes(6)
      assert length(cubes) == 15
      {creature, cube} = Enum.find(PathData.datacube_creatures(), fn {_c, d} -> d in cubes end)
      assert Scientist.datacube_step(row(2136), creature, MapSet.new()) == {:add, 1}
      assert Scientist.datacube_step(row(2136), creature, MapSet.new([cube])) == nil
    end
  end

  describe "Settler" do
    test "Northern Wilds hub: costs in Salvaged Machine Parts, one bundle, more bundles" do
      group = PathData.row(:improvement_group, 11)
      hub = PathData.row(:settler_hub, 46)
      improvement = Settler.tier(group, 0)
      assert Settler.costs(hub, improvement) == [{14_400, 5}]
      assert Settler.contribution(group, 0) == 1
      assert PathData.resource_node(14_400) == 25_492

      first = Settler.built(nil, group, 0, 1_000, "Tester")
      assert %{bundles: 1, expires_at: 301_000, owners: ["Tester"]} = first
      second = Settler.built(first, group, 0, 2_000, "Other")
      assert second.bundles == 2 and second.expires_at == 601_000
      assert second.owners == ["Other", "Tester"]
      assert Settler.tier(group, 3) == nil
    end

    test "civil service tasks at a depot, public safety quests" do
      mayor = row(2121)

      [{x, y, z} | _] =
        for t <- [17_638],
            {:ok, wl} <- [BezgelorData.Store.get(:world_locations, t)],
            do: {wl.position0, wl.position1, wl.position2}

      assert 0 in Settler.mayor_bits(mayor, {x, y, z})
      assert Settler.mayor_bits(mayor, {x + 100, y, z}) == []

      assert Settler.sheriff_bit(row(2120), 3889) == 0
      assert Settler.sheriff_bit(row(2120), 1) == nil
    end

    test "a hub spawns nodes for every resource item with a known resource creature" do
      hub = PathData.row(:settler_hub, 21)
      assert Settler.resource_items(hub) == [14_404, 14_403]
      assert Settler.node_items(hub) == [14_404, 14_403]
      assert is_integer(PathData.resource_node(14_404))
      assert is_integer(PathData.resource_node(14_403))
    end

    test "a hub without resource places rings its depots" do
      hub = PathData.row(:settler_hub, 116)
      places = Settler.node_places(hub, %{26_351 => [{0.0, 0.0, 0.0}]})
      assert length(places) == 6
      assert Enum.all?(places, fn {x, _, z} -> abs(:math.sqrt(x * x + z * z) - 35.0) < 0.01 end)
    end

    test "ring nodes stand on the terrain, not at the depot's height" do
      hub = PathData.row(:settler_hub, 116)
      depot = {0.0, -977.0, 0.0}
      # a slope: the ground rises 4 m east of the depot
      slope = fn x, _z -> -977.0 + x / 35.0 * 4.0 end
      places = Settler.node_places(hub, %{26_351 => [depot]}, slope)
      assert length(places) == 6
      assert Enum.all?(places, fn {x, y, _z} -> abs(y - slope.(x, 0)) < 1.0e-9 end)
      assert Enum.any?(places, fn {_x, y, _z} -> abs(y - -977.0) > 3.0 end)
    end

    test "a ring keeps the depot's height where the terrain is missing or far from it (a depot inside a structure)" do
      hub = PathData.row(:settler_hub, 128)
      depot = {0.0, -1326.0, 0.0}

      for height_fun <- [fn _, _ -> nil end, fn _, _ -> -1067.8 end] do
        places = Settler.node_places(hub, %{26_502 => [depot]}, height_fun)
        assert length(places) == 6
        assert Enum.all?(places, fn {_x, y, _z} -> y == -1326.0 end)
      end
    end

    test "a project's resources and depot" do
      assert %{depot: 35_818, count: 30, resources: [{0, 35_819, 39_524, 1}]} =
               Settler.project(row(1980))
    end
  end

  test "bits helper" do
    assert Missions.bit?(%{objective_flags: bsl(1, 3)}, 3)
    refute Missions.bit?(%{objective_flags: 0}, 0)
  end
end
