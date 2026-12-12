defmodule BezgelorWorld.Scripts.ExileStatusReportTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @report 51_022
  @quest 8964
  @beside {-2332.4, -951.8, -4951.5}

  test "the completed quest unlocks a report the activating player can read again" do
    id = 73_200 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    bindings =
      for {module, args} <- Registry.lookup(:creature, @report),
          do: {:creature, [@report], module, args}

    zone = start_zone(world_id: 1387, instance_id: id, scripts: bindings)
    [%{entity: %{guid: report}}] = creatures_of(zone, @report, @beside, 5.0)

    player =
      enter(zone, connection(), id: id, position: @beside, character: [level: 5, faction_id: 166])

    # A direct cast before completion must not show the report, even if sent
    # without going through the client's activation prerequisite.
    Instance.activate_unit(zone, player, report, :cast, 201)
    refute_packet(:server_story_panel_custom_show, 3_000)

    {:ok, _} = Instance.quest_command(zone, player, {:add, @quest})
    {:ok, _} = Instance.quest_command(zone, player, {:finish, @quest})

    for cast <- [202, 203] do
      Instance.activate_unit(zone, player, report, :cast, cast)

      assert <<464_282::little-32, 0::little-32, 0, 0::little-32, 1::little-32, 10_000::little-32,
               1::little-32>> =
               await_packet(:server_story_panel_custom_show, 5_000)
    end
  end
end
