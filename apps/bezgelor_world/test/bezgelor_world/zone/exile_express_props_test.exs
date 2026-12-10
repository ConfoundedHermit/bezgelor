defmodule BezgelorWorld.Zone.ExileExpressPropsTest do
  use ExUnit.Case, async: false

  alias BezgelorWorld.Zone.Creatures

  test "each Exile Express delivery unit replaces its map furniture" do
    assert {:ok, spawns, _designed} = Creatures.world_spawn_defs(51)

    # The furniture in Eastern.3b48.area. The two bench units use displays that match
    # their delivery locations' container (Merchant) and weapons crate (Military).
    for {creature_id, prop, display, at} <- [
          {20_787, 960_343, 30_557, [4265.590, -814.805, -2446.712]},
          {20_788, 954_373, 23_438, [4247.060, -803.462, -2338.760]},
          {20_789, 954_166, 30_558, [4215.157, -810.962, -2161.186]},
          {20_790, 957_819, 22_594, [4188.760, -810.962, -2233.920]}
        ] do
      assert [spawn] = Enum.filter(spawns, &(&1.creature_id == creature_id))
      assert spawn[:active_prop_id] == prop
      assert spawn.display_info == display
      assert spawn.position == at
    end
  end
end
