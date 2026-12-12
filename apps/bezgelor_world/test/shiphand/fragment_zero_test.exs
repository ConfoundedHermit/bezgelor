defmodule BezgelorWorld.Shiphand.FragmentZeroTest do
  @moduledoc """
  They Came from Fragment Zero! in a real zone instance (ScriptCase), every packet checked by the client oracle when it is
  available: the event runs from the first search to Captain Hugo's last word, each wing's creatures appear as their step
  begins, the three prototypes, Project "Matron" and the Life-Overseer are the objectives' kills, the optional objectives make
  the medal, and the end is reported to the group finder.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorData.Instances
  alias BezgelorWorld.Scripts.{Expedition, FragmentZero}

  @world 3180
  @event 680

  defp zone, do: shiphand_zone(FragmentZero, FragmentZero.Event, @event)
  defp map_hook(zone, hook, args), do: trigger(zone, "FragmentZero", hook, args)

  describe "the data" do
    test "the instance document is valid and every definition names known objectives" do
      doc = Instances.for_world(@world)
      assert doc["slug"] == "fragment-zero"
      assert Instances.validate(doc) == []
      assert doc["public_event_ids"] == [@event]

      definition = BezgelorWorld.PublicEvent.Definitions.get(@event)
      template = BezgelorData.PublicEvents.template(@event)
      ids = Enum.map(template.objectives, & &1.id)

      for step <- definition.sequence, id <- step, do: assert(id in ids, "objective #{id}")
      for id <- definition.bonus ++ definition.enter, do: assert(id in ids)
      for {id, _} <- definition.credit, do: assert(id in ids)

      for %{phase: p} <- definition.phase_on,
          do: assert(p in Instances.phases(doc), "phase #{p} has spawns")
    end

    test "every phase of the document spawns what the data counts" do
      doc = Instances.for_world(@world)

      for {phase, n} <- doc["phases"]["counts"], phase != "0" do
        spawns =
          Enum.count(
            Expedition.phase_actions(@world, String.to_integer(phase)),
            &match?({:spawn, _, _, _}, &1)
          )

        assert spawns == n, "phase #{phase}: #{spawns} spawns, data has #{n}"
      end
    end

    test "the Cargo Crates spawn as CollectableUnits, as their Creature2 says; the other spawns keep their kind" do
      doc = Instances.for_world(@world)
      spawns = Instances.spawns(doc, :normal)
      crates = Enum.filter(spawns, &(&1.creature_id == 67_965))
      assert length(crates) == 10
      assert Enum.all?(crates, &(&1.entity_type == 8))

      # (the airlocks' iris doors are doors: entity type 4, given by the data)
      doors = Enum.filter(spawns, &(&1.creature_id == 65_769))
      assert length(doors) == 6 and Enum.all?(doors, &(&1.entity_type == 4))

      assert spawns
             |> Enum.reject(&(&1.creature_id in [67_965, 65_769]))
             |> Enum.all?(&(&1.entity_type == nil))

      phase0 =
        for {:spawn, 67_965, _, opts} <- Expedition.phase_actions(@world, 0), do: opts.entity_type

      assert phase0 == List.duplicate(8, 10)
    end

    test "the friendly Skeech that leads the group is the one phase 1 spawns, and it walks from its anchor to the ambush" do
      guide = Instances.for_world(@world)["shiphand"]["guide"]
      assert guide["creature"] == 67_991
      assert guide["adopt"] == true
      assert guide["path"] == [48_709, 49_225]
      assert guide["start"] == %{"event" => @event, "objective" => 4_422, "status" => "active"}

      assert [{:spawn, 67_991, _, _}] =
               for({:spawn, _, _, _} = a <- Expedition.phase_actions(@world, 1), do: a)
    end

    test "the veteran document spawns the veteran rows of the bosses" do
      veteran = for {:spawn, id, _, _} <- Expedition.phase_actions(@world, 3, :veteran), do: id
      assert 69_672 in veteran and 69_673 in veteran and 69_674 in veteran
      assert 67_526 not in veteran
      assert [{:spawn, 69_664, _, _}] = Expedition.phase_actions(@world, 8, :veteran)
    end
  end

  describe "the run" do
    test "from the first search to Captain Hugo: gold when every optional objective is done" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()

      assert eventually(fn -> event(zone, @event) end, 3_000)
      assert %{status: :active} = objective(zone, @event, 4397)

      for id <- [4416, 4431, 4448, 4632, 4635, 4690],
          do: assert(%{status: :active} = objective(zone, @event, id))

      assert %{status: :inactive} = objective(zone, @event, 4422)

      # The first search is done by standing at its anchor; the friendly Skeech waits there (phase 1).
      move(zone, player, wl(48_709))
      await_status(zone, @event, 4397, :succeeded)
      await_status(zone, @event, 4422, :active)
      assert eventually(fn -> count_of(zone, 67_991) == 1 end, 10_000)

      # Following it to the ambush opens the ambush (phase 2): eight Skeech come out of the anchors round it.
      move(zone, player, wl(49_225))
      await_status(zone, @event, 4422, :succeeded)
      await_status(zone, @event, 4425, :active)
      assert eventually(fn -> count_of(zone, 67_999) + count_of(zone, 68_000) == 8 end, 10_000)
      kill_all(zone, [67_999, 68_000])
      await_status(zone, @event, 4425, :succeeded)

      # The Pell projections lead to the Incubation Complex; its creatures come in with the step (phase 3).
      await_status(zone, @event, 4426, :active)

      assert eventually(
               fn -> count_of(zone, 67_966) == 1 and count_of(zone, 67_526) == 1 end,
               10_000
             )

      assert count_of(zone, 68_811) + count_of(zone, 68_812) == 30
      move(zone, player, wl(48_711))
      await_status(zone, @event, 4426, :succeeded)
      move(zone, player, wl(48_521))
      await_status(zone, @event, 4421, :succeeded)

      # The three prototypes in any order, Crewmate Jo's corpse, the eggs.
      for id <- [4423, 4449, 4450, 4424],
          do: assert(%{status: :active} = objective(zone, @event, id))

      kill_all(zone, [67_527, 67_528, 67_526])
      for id <- [4423, 4449, 4450], do: await_status(zone, @event, id, :succeeded)
      kill_all(zone, [68_811, 68_812])
      await_status(zone, @event, 4632, :succeeded)
      advance(zone, @event, 4424)
      await_status(zone, @event, 4424, :succeeded)
      move(zone, player, wl(48_717))
      await_status(zone, @event, 4427, :succeeded)

      # The Biomatics Chamber (phase 4): three panels and Crewmate Syrus arrive before the boss.
      await_status(zone, @event, 4429, :active)

      assert eventually(
               fn -> count_of(zone, 68_856) == 3 and count_of(zone, 67_931) == 1 end,
               10_000
             )

      move(zone, player, wl(48_712))
      await_status(zone, @event, 4420, :active)
      assert %{status: :inactive, count: 0} = objective(zone, @event, 4417)

      # Reports 2273 and 2296: killing an already-present Matron here used to strand 4417.
      early_matrons = alive_of(zone, 69_088)
      kill_all(zone, [69_088])
      assert alive_of(zone, 69_088) == 0

      move(zone, player, wl(48_732))
      await_status(zone, @event, 4417, :active)

      assert eventually(fn -> alive_of(zone, 69_088) == 1 end, 3_000),
             "Matron is missing when 4417 opens (#{early_matrons} present before it opened)"

      assert early_matrons == 0
      kill_all(zone, [69_088])
      await_status(zone, @event, 4417, :succeeded)
      assert %{status: :active, count: 0} = objective(zone, @event, 4432)
      advance(zone, @event, 4432)
      advance(zone, @event, 4635, 3)
      await_status(zone, @event, 4635, :succeeded)
      move(zone, player, wl(48_657))
      await_status(zone, @event, 4418, :succeeded)

      # The Creche (phase 5): the Life-Overseer and Captain Hugo.
      await_status(zone, @event, 4430, :active)

      assert eventually(
               fn -> count_of(zone, 67_522) == 1 and count_of(zone, 67_961) == 1 end,
               10_000
             )

      move(zone, player, wl(48_713))
      await_status(zone, @event, 4430, :succeeded)
      move(zone, player, wl(48_680))
      await_status(zone, @event, 4443, :succeeded)
      kill_all(zone, [67_522])
      await_status(zone, @event, 4444, :succeeded)
      advance(zone, @event, 4445)
      await_status(zone, @event, 4445, :succeeded)
      move(zone, player, wl(48_682))
      await_status(zone, @event, 4446, :succeeded)

      # Hugo has a way out (phase 6); the way back is watched by Skeech (phase 7); the ship is the last place.
      assert eventually(fn -> count_of(zone, 68_886) == 1 end, 10_000)
      advance(zone, @event, 4641)
      await_status(zone, @event, 4447, :active)
      assert eventually(fn -> count_of(zone, 68_854) == 1 end, 10_000)
      move(zone, player, wl(48_683))
      await_status(zone, @event, 4447, :succeeded)
      await_status(zone, @event, 4642, :active)

      # The optional objectives: hordes, crates, recordings.
      advance(zone, @event, 4416, 20)
      advance(zone, @event, 4431, 10)
      advance(zone, @event, 4448, 2)

      advance(zone, @event, 4642)
      assert %{status: :success} = event(zone, @event)
      assert event(zone, @event).medals == %{7_701 => 3}
      assert_action(zone, {:match, :finish, :success})
      assert_packets_accepted()
    end

    test "when the event finishes the map script reports the match as over" do
      zone = zone()
      enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      assert :ok = activity(zone, {:stop, @event, :success})
      assert_action(zone, {:match, :finish, :success})
    end

    test "a failed event is reported as a failure" do
      zone = zone()
      enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      assert :ok = activity(zone, {:stop, @event, :failure})
      assert_action(zone, {:match, :finish, :failure})
    end
  end

  describe "the way out" do
    @exit_ship 69_013

    test "the client's exit object, Creature2 69013 on InstancePortal 185 (an exit), is the instance's exit portal" do
      doc = Instances.for_world(@world)
      assert [entrance] = Enum.filter(doc["entrances"], &(&1["kind"] == "exit_portal"))
      assert entrance["creature_id"] == @exit_ship
      assert entrance["instance_portal_id"] == 185

      assert {:ok, %{direction: :exit, instance_portal_id: 185}} =
               BezgelorWorld.Instances.portal(@exit_ship)
    end

    test "the exit ship stands once the event has finished, in success and in failure" do
      for {result, id} <- [{:success, 7_711}, {:failure, 7_712}] do
        zone = zone()
        enter_sturdy(zone, connection(), position: wl(48_725), id: id)
        flush()
        assert eventually(fn -> event(zone, @event) end, 3_000)
        assert count_of(zone, @exit_ship) == 0, "the exit ship stands before the end"

        assert :ok = activity(zone, {:stop, @event, result})

        assert eventually(fn -> count_of(zone, @exit_ship) == 1 end, 10_000),
               "after #{result}: #{count_of(zone, @exit_ship)} exit ships"

        assert [ship] = creatures_of(zone, @exit_ship, {0.0, 0.0, 0.0}, 100_000.0)
        {x, _y, z} = ship.entity.position
        assert_in_delta x, 9_859.7, 0.5
        assert_in_delta z, -5_832.5, 0.5
      end
    end

    test "the exit ship is not put up while fragment_zero_exit is off" do
      Application.put_env(:bezgelor_world, :fragment_zero_exit, false)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :fragment_zero_exit) end)

      zone = zone()
      enter_sturdy(zone, connection(), position: wl(48_725), id: 7_713)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      assert :ok = activity(zone, {:stop, @event, :success})
      assert_action(zone, {:match, :finish, :success})
      refute eventually(fn -> count_of(zone, @exit_ship) > 0 end, 1_500)
    end
  end

  describe "the friendly Skeech leads the group" do
    test "once Follow the friendly Skeech is active, the Skeech walks ahead toward the ambush" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      move(zone, player, wl(48_709))
      await_status(zone, @event, 4397, :succeeded)
      await_status(zone, @event, 4422, :active)
      assert eventually(fn -> count_of(zone, 67_991) == 1 end, 10_000)

      distance = fn -> skeech_distance_to(zone, wl(49_225)) end
      start = distance.()
      assert start > 100.0

      # the group is near it, so it walks (its route is the instance document's: 48709 to 49225)
      assert eventually(fn -> distance.() < start - 10.0 end, 15_000),
             "the Skeech stands at #{inspect(distance.())} m from the ambush"

      assert count_of(zone, 67_991) == 1,
             "the phase's Skeech is the one that walks, not a second one"
    end
  end

  # Reports 1017 and 1249: after the ambush nothing leads on. The friendly Skeech's only step is 4422; the next three moves
  # (4426, 4429, 4430) say "follow the Life-Overseer projections", and the client has one projection for each place
  # (Creature2 69061 DURINGAMBUSH, 69058 OUTSIDEXENO, 69059 OUTSIDEGRONYX, 69060 OUTSIDEPELL) with a visibility
  # prerequisite on the event's objectives (36625-36628). Each stands while its condition holds.
  describe "the Life-Overseer's projections lead on after the ambush" do
    test "the data: four projections, each shown and hidden by the objectives of its visibility prerequisite" do
      projections = Instances.for_world(@world)["shiphand"]["projections"]

      shown =
        for p <- projections,
            into: %{},
            do:
              {p["creature"],
               {p["at"], p["start"]["objective"], p["start"]["status"], p["stop"]["objective"]}}

      assert shown == %{
               69_061 => {49_225, 4425, "active", 4426},
               69_058 => {48_711, 4425, "succeeded", 4426},
               69_059 => {48_712, 4427, "succeeded", 4417},
               69_060 => {48_713, 4417, "succeeded", 4444}
             }

      for p <- projections do
        assert p["stop"]["status"] == "succeeded"
        assert p["provenance"] in ["derived", "guess"] and is_binary(p["basis"])
      end
    end

    test "from the ambush to the Creche, a projection stands at the next place while its step is ahead" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      shown = fn -> for id <- [69_061, 69_058, 69_059, 69_060], count_of(zone, id) > 0, do: id end
      assert shown.() == []

      move(zone, player, wl(48_709))
      await_status(zone, @event, 4422, :active)
      move(zone, player, wl(49_225))
      await_status(zone, @event, 4425, :active)

      assert eventually(fn -> shown.() == [69_061] end, 10_000),
             "during the ambush: #{inspect(shown.())}"

      kill_all(zone, [67_999, 68_000])
      await_status(zone, @event, 4425, :succeeded)

      assert eventually(fn -> shown.() == [69_061, 69_058] end, 10_000),
             "after the ambush: #{inspect(shown.())}"

      assert [_] = creatures_of(zone, 69_058, wl(48_711), 3.0),
             "the projection waits outside the Incubation Complex"

      move(zone, player, wl(48_711))
      await_status(zone, @event, 4426, :succeeded)
      assert eventually(fn -> shown.() == [] end, 10_000), "at the airlock: #{inspect(shown.())}"

      for id <- [4421, 4423, 4449, 4450, 4424, 4427], do: advance(zone, @event, id)
      await_status(zone, @event, 4427, :succeeded)

      assert eventually(fn -> shown.() == [69_059] end, 10_000),
             "out of the Incubation Complex: #{inspect(shown.())}"

      assert [_] = creatures_of(zone, 69_059, wl(48_712), 3.0)

      for id <- [4429, 4420, 4417], do: advance(zone, @event, id)
      await_status(zone, @event, 4417, :succeeded)

      assert eventually(fn -> shown.() == [69_060] end, 10_000),
             "Matron defeated: #{inspect(shown.())}"

      assert [_] = creatures_of(zone, 69_060, wl(48_713), 3.0)

      for id <- [4432, 4418, 4430, 4443, 4444], do: advance(zone, @event, id)
      await_status(zone, @event, 4444, :succeeded)

      assert eventually(fn -> shown.() == [] end, 10_000),
             "the Life-Overseer defeated: #{inspect(shown.())}"
    end

    # Retest A27 (1.1.4): "a huge green hologram with 5 copies on top of each other", then one that never appeared and one
    # that never vanished. The ambush objective 4425 reports `active` again on every kill it counts, and each report
    # started the projection once more.
    test "each projection stands once: the ambush's kills, one at a time, do not stack copies of it" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_702)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      move(zone, player, wl(48_709))
      await_status(zone, @event, 4422, :active)
      move(zone, player, wl(49_225))
      await_status(zone, @event, 4425, :active)
      assert eventually(fn -> count_of(zone, 69_061) > 0 end, 10_000)

      ambushers = fn ->
        for id <- [67_999, 68_000],
            c <- creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0),
            c.ai.state != :dead,
            do: c
      end

      assert length(ambushers.()) == 8

      for n <- 1..7 do
        [c | _] = ambushers.()
        damage(zone, c.entity.guid, player_guid(), 100_000_000)
        assert eventually(fn -> length(ambushers.()) == 8 - n end, 5_000)
        assert eventually(fn -> objective(zone, @event, 4425).count == n end, 5_000)

        assert count_of(zone, 69_061) == 1,
               "after #{n} of the eight ambushers: #{count_of(zone, 69_061)} copies of the ambush projection"
      end

      [last] = ambushers.()
      damage(zone, last.entity.guid, player_guid(), 100_000_000)
      await_status(zone, @event, 4425, :succeeded)

      assert eventually(fn -> count_of(zone, 69_058) == 1 end, 10_000)

      assert count_of(zone, 69_061) == 1,
             "the ambush projection: #{count_of(zone, 69_061)} copies"

      assert count_of(zone, 69_058) == 1,
             "the Incubation Complex projection: #{count_of(zone, 69_058)} copies"

      move(zone, player, wl(48_711))
      await_status(zone, @event, 4426, :succeeded)

      assert eventually(fn -> count_of(zone, 69_061) + count_of(zone, 69_058) == 0 end, 10_000),
             "at the airlock: #{count_of(zone, 69_061)} + #{count_of(zone, 69_058)} still stand"

      assert script_errors(zone) == []
    end

    test "the event's end takes a standing projection away (a failed or reset run leaves none behind)" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_703)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      move(zone, player, wl(48_709))
      await_status(zone, @event, 4422, :active)
      move(zone, player, wl(49_225))
      await_status(zone, @event, 4425, :active)
      assert eventually(fn -> count_of(zone, 69_061) == 1 end, 10_000)

      assert :ok = activity(zone, {:stop, @event, :failure})

      assert eventually(fn -> count_of(zone, 69_061) == 0 end, 10_000),
             "after the event failed: #{count_of(zone, 69_061)} ambush projections still stand"
    end
  end

  describe "Level 2: what else the mission does" do
    test "a player who joins gets Fragment Zero's low gravity and a space helmet" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      assert_action(zone, {:apply_aura, ^player, 77_905})
      assert_action(zone, {:apply_aura, ^player, 78_215})
    end

    test "the ambush roots the group for 6 s when its phase begins, and the Skeech come out of the anchors round it" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      move(zone, player, wl(48_709))
      await_status(zone, @event, 4422, :active)
      move(zone, player, wl(49_225))
      await_status(zone, @event, 4425, :active)
      assert_action(zone, {:apply_aura, :players, 76_786})
      assert eventually(fn -> count_of(zone, 67_999) + count_of(zone, 68_000) == 8 end, 10_000)
    end

    test "a smashed Xenobite egg lets a hatchling out, which attacks" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      # (the run to the Incubation Complex; the eggs are phase 3)
      :ok = activity(zone, {:advance, @event, 4397, 1})
      move(zone, player, wl(49_225))
      kill_all(zone, [])
      :ok = activity(zone, {:advance, @event, 4422, 1})
      await_status(zone, @event, 4425, :active)
      kill_all(zone, [67_999, 68_000])
      await_status(zone, @event, 4426, :active)
      assert eventually(fn -> count_of(zone, 68_811) + count_of(zone, 68_812) == 30 end, 10_000)
      assert count_of(zone, 69_134) == 0

      [egg | _] =
        creatures_of(zone, 68_811, {0.0, 0.0, 0.0}, 100_000.0) ++
          creatures_of(zone, 68_812, {0.0, 0.0, 0.0}, 100_000.0)

      damage(zone, egg.entity.guid, player_guid(), 100_000_000)
      assert eventually(fn -> count_of(zone, 69_134) == 1 end, 10_000)
    end

    test "the surface refills while the hordes are the optional goal, up to twelve, and stops when it is done" do
      zone = zone()
      enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      hordes = fn ->
        Enum.sum(for id <- [67_516, 67_518, 67_519, 67_520], do: alive_of(zone, id))
      end

      assert hordes.() == 0

      for _ <- 1..4, do: map_hook(zone, :on_timer, [{:wave, "hordes"}, nil])
      assert eventually(fn -> hordes.() == 12 end, 5_000)
      map_hook(zone, :on_timer, [{:wave, "hordes"}, nil])
      Process.sleep(300)
      assert hordes.() == 12, "the cap holds"

      advance(zone, @event, 4416, 20)
      await_status(zone, @event, 4416, :succeeded)
      kill_all(zone, [67_516, 67_518, 67_519, 67_520])
      assert eventually(fn -> hordes.() == 0 end, 5_000)
      map_hook(zone, :on_timer, [{:wave, "hordes"}, nil])
      Process.sleep(300)
      assert hordes.() == 0, "done: no more"
    end

    test "Captain Hugo runs for the ship once the way back begins, and waits when nobody is near" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(49_299), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      # the way back is the step after "see if Hugo has a way out": advance the earlier steps through the GM interface
      for id <- [
            4397,
            4422,
            4425,
            4426,
            4421,
            4423,
            4449,
            4450,
            4424,
            4427,
            4429,
            4420,
            4417,
            4432,
            4418,
            4430,
            4443,
            4444,
            4445,
            4446,
            4641
          ] do
        :ok = activity(zone, {:advance, @event, id, 60})
      end

      await_status(zone, @event, 4447, :active)
      assert eventually(fn -> count_of(zone, 68_860) == 1 end, 10_000)
      move(zone, player, wl(49_299))
      map_hook(zone, :on_timer, [:escort, nil])
      {x, y, z} = wl(48_719)
      assert_action(zone, {:move_to, {:spawned, :escort}, {^x, ^y, ^z}, 7.0})

      move(zone, player, wl(48_683))
      map_hook(zone, :on_timer, [:escort, nil])
      assert_action(zone, {:stop, {:spawned, :escort}})
    end
  end

  defp skeech_distance_to(zone, point) do
    [skeech] = creatures_of(zone, 67_991, point, 500.0)
    BezgelorWorld.Script.Context.distance(skeech.entity.position, point)
  end
end
