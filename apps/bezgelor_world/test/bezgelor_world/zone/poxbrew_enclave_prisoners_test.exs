defmodule BezgelorWorld.Zone.PoxbrewEnclavePrisonersTest do
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Zone.Creatures

  @world 22
  @cage 13_276
  @prisoner 13_284
  @prop_ids [6_545_530_479_236, 6_549_825_446_532, 6_554_120_413_828]

  test "each Black Hoods Cage keeps its prop binding and has one separate Enclave Prisoner" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@world)
    defs = Enum.filter(defs, &(&1.creature_id in [@cage, @prisoner]))
    {_, cs} = Creatures.load_spawns(Creatures.new(@world), spawns: defs)
    units = Map.values(cs.creatures)
    cages = Enum.filter(units, &(&1.entity.creature_id == @cage))
    prisoners = Enum.filter(units, &(&1.entity.creature_id == @prisoner))

    assert length(cages) == 3
    assert length(prisoners) == 3
    refute Faction.kill_target?(@prisoner)
    refute 1154 in Relations.target_groups(@prisoner)

    prop_ids =
      for cage <- cages do
        packet = ServerEntityCreate.from_creature(cage)
        assert %{entity_type: 10, display_info: 22_944} = packet
        assert [prisoner] = Enum.filter(prisoners, &(&1.entity.position == cage.entity.position))

        create = ServerEntityCreate.from_creature(prisoner)
        assert %{entity_type: 0, active_prop_id: 0, faction1: 219, faction2: 219} = create
        assert create.display_info > 0
        assert create.outfit_info > 0
        refute Faction.units_hostile?(%{type: :player, faction: 166}, prisoner.entity)
        refute Faction.units_hostile?(%{type: :player, faction: 167}, prisoner.entity)

        packet.active_prop_id
      end

    assert Enum.sort(prop_ids) == @prop_ids
  end
end
