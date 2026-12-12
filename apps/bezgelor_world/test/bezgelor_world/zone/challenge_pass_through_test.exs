defmodule BezgelorWorld.Zone.ChallengePassThroughTest do
  @moduledoc """
  Loftite Collector (challenge 40, "Collect loftite crystals before time runs out", an Item challenge
  whose reward pane 5301 is the Loftite Crystal 13120): the crystals are collected by jumping through
  them, as for By Leaps and Bounds (5076). The zone credited that to the player's quests and path,
  but not to their challenges, so the challenge never counted (143 activations, no completion in
  production; reports 1411, 1066, 1230, 1277).
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 180_000

  alias BezgelorWorld.TestHelpers
  alias BezgelorWorld.Zone.Instance

  @challenge 40
  @pane 5301
  @crystal 13_120
  # Where report 543 was made, among the cliffs' crystals (world 51).
  @reported {3587.0, -992.0, -4590.0}

  setup do
    zone = start_zone(world_id: 51, instance_id: 510_000 + System.unique_integer([:positive]))
    [crystal | _] = creatures_of(zone, @crystal, @reported, 80.0)
    {:ok, zone: zone, crystal: crystal}
  end

  defp count(zone, guid) do
    case activity(zone, {:player_challenges, guid}) do
      %{challenges: %{active: %{@challenge => %{count: n}}}} -> n
      _ -> :none
    end
  end

  defp join(zone, position) do
    guid = enter(zone, connection(), position: position, character: [level: 10], health: 9_000)
    collect_packets(200)
    activity(zone, {:challenge, guid, :unlock, @challenge, 0})
    activity(zone, {:challenge, guid, :activate, @challenge, 0})
    guid
  end

  test "the pane of Loftite Collector holds the crystal", %{crystal: crystal} do
    assert {:ok, %{type: 1, data0: @crystal}} = BezgelorData.Store.get(:target_groups, @pane)
    assert crystal.entity.creature_id == @crystal
  end

  test "a crystal counts once for the running challenge, disappears, and respawns", %{
    zone: zone,
    crystal: crystal
  } do
    {x, y, z} = crystal.entity.position
    far = {x, y, z - 6.0}
    guid = join(zone, far)
    crystal_guid = crystal.entity.guid
    {world, instance} = zone
    via = Instance.via_tuple(world, instance)

    # Use a fixed delay in this instance so the follow-up move precedes the next spawn.
    :ok =
      Instance.update_creature(zone, crystal_guid, fn creature ->
        put_in(creature.spawn_def.respawn_time_ms, 5_000)
      end)

    assert count(zone, guid) == 0

    Instance.player_moved(zone, guid, far, nil)
    Instance.player_moved(zone, guid, crystal.entity.position, nil)
    _ = Instance.info(zone)
    assert count(zone, guid) == 1, "passing through the crystal did not count for the challenge"

    assert %{despawned: true, incarnation: life} =
             :sys.get_state(via).zone_creatures.creatures[crystal_guid]

    Instance.player_moved(zone, guid, far, nil)
    Instance.player_moved(zone, guid, crystal.entity.position, nil)
    _ = Instance.info(zone)
    assert count(zone, guid) == 1

    TestHelpers.wait_until(
      fn -> :sys.get_state(via).zone_creatures.creatures[crystal_guid].incarnation != life end,
      10_000
    )

    Instance.player_moved(zone, guid, far, nil)
    Instance.player_moved(zone, guid, crystal.entity.position, nil)
    assert count(zone, guid) == 2
  end
end
