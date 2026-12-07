defmodule BezgelorWorld.Spell.DefaultAttackDisarmZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @pos {1_000.0, 10.0, 1_000.0}
  @sword_strike 55_543
  @punch 26_434
  # The client's test Melee Disarm spell applies CC state 3 for two seconds.
  @disarm 2_030

  test "an equipped Warrior punches while Disarmed and swings the sword again after expiry" do
    {{world_id, instance_id} = zone, world_id} = start_zone()
    target = spawn_creature(world_id, ahead(@pos, 0.0, 2.0), health: 10_000)
    :ok = Instance.update_creature(zone, target, &Map.put(&1, :auto_attack, false))

    id = System.unique_integer([:positive])
    guid = EntityId.player(id)
    # The fixture creature's faction (171) is hostile to 166, not 167.
    character = %{
      id: id,
      class: 1,
      level: 3,
      faction_id: 166,
      equipped: [%{item_id: 81_346, slot: 16}]
    }

    player = %Entity{guid: guid, type: :player, name: "Warrior", level: 3, position: @pos}
    :ok = Instance.enter(zone, player, character, connection(id))
    Instance.set_target(zone, guid, target)
    assert_attack(zone, guid, id, target, @sword_strike)

    send(
      GenServer.whereis(Instance.via_tuple(world_id, instance_id)),
      {:creature_delayed_cast, target,
       %{spell4_id: @disarm, target_id: guid, user_initiated: false}}
    )

    assert eventually(fn -> disarmed?(zone, guid) end)
    assert_attack(zone, guid, id, target, @punch)
    assert disarmed?(zone, guid)

    assert eventually(fn -> not disarmed?(zone, guid) end)
    assert_attack(zone, guid, id, target, @sword_strike)
  end

  defp disarmed?(zone, guid),
    do: Enum.any?(Instance.spell_state(zone, guid).auras, &(&1.cc_state == 3))

  defp assert_attack(zone, guid, character_id, target, spell4_id) do
    before = creature(zone, target).entity.health
    Instance.default_attack(zone, guid)

    assert eventually(
             fn ->
               Enum.any?(collect(50, character_id), fn
                 {:server_spell_start, data} -> started_spell(data) == spell4_id
                 _ -> false
               end)
             end,
             1_500,
             "default attack did not start spell #{spell4_id}"
           )

    assert eventually(fn -> creature(zone, target).entity.health < before end)
  end

  defp started_spell(data) do
    {:ok, _cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell4_id, _reader} = PacketReader.read_bits(reader, 18)
    spell4_id
  end
end
