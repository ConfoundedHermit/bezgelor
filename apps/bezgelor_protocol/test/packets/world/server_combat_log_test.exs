defmodule BezgelorProtocol.Packets.World.ServerCombatLogTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerCombatLog

  test "heal and Multi-Heal have distinct types and the same packed fields" do
    heal = %{
      amount: 180,
      overheal: 20,
      absorption: 3,
      effect_type: 10,
      cast_data: %{
        caster_id: 0x4000_0101,
        target_id: 0x4000_0202,
        spell4_id: 94_123,
        combat_result: 2
      }
    }

    for {entry, type} <- [heal: 12, multi_heal: 13] do
      assert {:ok, writer} =
               ServerCombatLog.write(%ServerCombatLog{entry: {entry, heal}}, PacketWriter.new())

      data = PacketWriter.to_binary(writer)
      assert byte_size(data) == 25

      assert {:ok, ^type, reader} = PacketReader.read_bits(PacketReader.new(data), 6)
      assert {:ok, 180, reader} = PacketReader.read_uint32(reader)
      assert {:ok, 20, reader} = PacketReader.read_uint32(reader)
      assert {:ok, 3, reader} = PacketReader.read_uint32(reader)
      assert {:ok, 10, reader} = PacketReader.read_bits(reader, 8)
      assert {:ok, 0x4000_0101, reader} = PacketReader.read_uint32(reader)
      assert {:ok, 0x4000_0202, reader} = PacketReader.read_uint32(reader)
      assert {:ok, 94_123, reader} = PacketReader.read_bits(reader, 18)
      assert {:ok, 2, reader} = PacketReader.read_bits(reader, 4)
      assert {:ok, 0, _reader} = PacketReader.read_bits(reader, 4)
    end
  end
end
