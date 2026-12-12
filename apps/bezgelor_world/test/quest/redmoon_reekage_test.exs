defmodule BezgelorWorld.Quest.RedmoonReekageTest do
  use BezgelorDb.DataCase, async: false

  import Bitwise, only: [band: 2]
  import BezgelorWorld.CombatCase, only: [spawn_creature: 3, view: 2]

  import BezgelorWorld.ScriptCase,
    only: [start_zone: 0, connection: 0, enter: 3, collect_packets: 1]

  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.QuestHandler.CastObjectiveAbility
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.Instance

  @quest 5576
  @objective 8221
  @stinkbomb 30_832
  @stinked_marauder 38_442
  @buccaneer 24_093
  @position {3820.5, -942.6, -262.9}

  test "a stinkbomb credits the Buccaneer without removing it during the target effects" do
    character = System.unique_integer([:positive])
    MemoryStore.reset(character)
    on_exit(fn -> MemoryStore.reset(character) end)
    quest = %{id: @quest, state: 1, flags: 2, objectives: [4], reset: nil}
    assert MapSet.member?(Abilities.wanted(QuestLog.new([quest])), {@stinkbomb, @objective})
    MemoryStore.save_quest(character, quest)

    {world, 1} = zone = start_zone()
    {x, y, z} = @position
    {tx, ty, tz} = position = {x + 8.0, y, z}

    target =
      spawn_creature(world, position,
        creature_id: @buccaneer,
        faction: 390,
        level: 25,
        health: 1000
      )

    conn = connection()

    caster =
      enter(zone, conn, id: character, position: @position, character: [class: 3, level: 27])

    view(target, conn)
    collect_packets(100)

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(17)
      |> PacketWriter.write_bits(@stinkbomb, 18)
      |> PacketWriter.write_uint32(target)
      |> PacketWriter.write_float32(tx)
      |> PacketWriter.write_float32(ty)
      |> PacketWriter.write_float32(tz)
      |> PacketWriter.to_binary()

    session = %{world_id: world, instance_id: 1, entity_guid: caster}
    assert {:ok, _} = CastObjectiveAbility.handle(payload, %{session_data: session})
    packets = collect_packets(2_500)

    assert [%{client_cast_id: 17, server_unique_id: cast_id}] =
             for({:server_spell_confirm_cast, payload} <- packets, do: Decode.confirm(payload))

    goes = for {:server_spell_go, payload} <- packets, do: Decode.go(payload)
    assert shows_target?(goes, cast_id, target)
    assert MemoryStore.dump(character).quests[@quest].objectives == [5]

    refute Enum.any?(packets, fn
             {:server_entity_destroy, <<^target::little-32, _::binary>>} -> true
             _ -> false
           end)

    refute MapSet.member?(Instance.hidden_units(zone, caster), target)

    assert Enum.any?(packets, fn
             {:server_spell_start, payload} ->
               start = Decode.start(payload)

               start.spell4_id == @stinked_marauder and
                 shows_target?(goes, start.server_unique_id, target)

             _ ->
               false
           end)
  end

  defp shows_target?(goes, cast_id, target) do
    Enum.any?(goes, fn go ->
      go.server_unique_id == cast_id and
        Enum.any?(go.targets, &(&1.unit_id == target and band(&1.flags, 0x4) != 0))
    end)
  end
end
