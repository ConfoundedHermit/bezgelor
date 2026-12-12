defmodule BezgelorWorld.Quest.SurfaceToAirPatrolTest do
  use ExUnit.Case, async: true

  alias BezgelorCore.Spline
  alias BezgelorData.Store
  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.Zone.Creatures

  @world 22
  @patrolship 23_417
  # WorldLocation2 50239, the optional high-ground objective's marker.
  @high_ground {-5664.496, -966.850, -197.581}

  test "the Deradune Exile Patrolships use their captured flight paths" do
    assert {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(@world)

    captured =
      for %{creature_id: @patrolship} = spawn <- spawns do
        # Build the enrichment explicitly so this also tests a warm cache when
        # the Store was started with fresh, unenriched spawn rows.
        [x, y, z] = spawn.position
        assert {:ok, config} = Store.find_entity_spline(@world, @patrolship, {x, y, z})
        assert {:ok, patrol} = Store.get_spline_as_patrol(config.spline_id)

        Map.merge(spawn, %{
          spline_config: config,
          patrol_waypoints: patrol.waypoints,
          patrol_mode: :cyclic,
          patrol_speed: 3.0
        })
      end

    assert {2, creatures} = Creatures.load_spawns(Creatures.new(@world), spawns: captured)

    paths =
      Map.new(Creatures.list(creatures), &{&1.spawn_def.patrol_path_id, &1.ai.patrol_spline})

    assert %{
             7168 => %Spline{spline_id: 7168, mode: 2, speed: -1.0} = cove_path,
             7169 => %Spline{spline_id: 7169, mode: 2, speed: -1.0} = hill_path
           } = paths

    assert_in_delta cove_path.cycle_ms, 19_966, 1
    assert_in_delta hill_path.cycle_ms, 13_300, 1

    {hx, hy, hz} = @high_ground

    for step <- 0..100 do
      {x, y, z} = Spline.position_at(hill_path, hill_path.cycle_ms * step / 100)
      distance = :math.sqrt((x - hx) ** 2 + (y - hy) ** 2 + (z - hz) ** 2)
      assert distance < CreatureView.view_range()
    end
  end
end
