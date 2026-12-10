defmodule BezgelorProtocol.Packets.World.QuestClientPacketsTest do
  @moduledoc """
  Client quest/interaction packets read from bytes written in NexusForever's
  layout (bit-packed, no alignment between fields).
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}

  alias BezgelorProtocol.Packets.World.{
    ClientEntityInteract,
    ClientQuestAbandon,
    ClientQuestAccept,
    ClientQuestComplete,
    ClientQuestRetry,
    ClientQuestSetIgnore,
    ClientQuestSetTracked
  }

  # Write `fields` ({value, bits}) the way NexusForever's GamePacketWriter does.
  defp nf_bytes(fields) do
    fields
    |> Enum.reduce(PacketWriter.new(), fn {value, bits}, w ->
      PacketWriter.write_bits(w, value, bits)
    end)
    |> PacketWriter.to_binary()
  end

  defp read(module, bytes) do
    {:ok, packet, reader} = module.read(PacketReader.new(bytes))
    {packet, reader}
  end

  test "ClientEntityInteract: UnitId uint32, Type 7 bits" do
    {packet, _} = read(ClientEntityInteract, nf_bytes([{0x4000_0123, 32}, {0x25, 7}]))
    assert packet == %ClientEntityInteract{unit_id: 0x4000_0123, type: 0x25}
    assert ClientEntityInteract.opcode() == :client_entity_interact
  end

  test "ClientQuestAccept: ItemLocation (Location 9 bits, BagIndex uint32), QuestId 15 bits" do
    {packet, _} = read(ClientQuestAccept, nf_bytes([{300, 9}, {0, 32}, {3480, 15}]))
    assert packet == %ClientQuestAccept{location: 300, bag_index: 0, quest_id: 3480}

    {packet, _} = read(ClientQuestAccept, nf_bytes([{0, 9}, {17, 32}, {0x7FFF, 15}]))
    assert packet == %ClientQuestAccept{location: 0, bag_index: 17, quest_id: 0x7FFF}
  end

  test "ClientQuestAbandon: QuestId 15 bits" do
    {packet, _} = read(ClientQuestAbandon, nf_bytes([{3480, 15}]))
    assert packet.quest_id == 3480
  end

  test "ClientQuestRetry: QuestId 15 bits, with a padding bit" do
    {packet, _} = read(ClientQuestRetry, nf_bytes([{0x7FFF, 15}]))
    assert packet == %ClientQuestRetry{quest_id: 0x7FFF}
    assert ClientQuestRetry.opcode() == :client_quest_retry
    assert {:error, _} = ClientQuestRetry.read(PacketReader.new(<<0xFF>>))
  end

  test "ClientQuestComplete: QuestId 15, RewardSelection 15, IsCommunicatorMsg 1" do
    {packet, _} = read(ClientQuestComplete, nf_bytes([{3480, 15}, {0, 15}, {0, 1}]))

    assert packet == %ClientQuestComplete{
             quest_id: 3480,
             reward_selection: 0,
             communicator: false
           }

    {packet, _} = read(ClientQuestComplete, nf_bytes([{4527, 15}, {5012, 15}, {1, 1}]))

    assert packet == %ClientQuestComplete{
             quest_id: 4527,
             reward_selection: 5012,
             communicator: true
           }
  end

  test "ClientQuestSetTracked: QuestId 15, Tracked 1" do
    {packet, _} = read(ClientQuestSetTracked, nf_bytes([{3480, 15}, {1, 1}]))
    assert packet == %ClientQuestSetTracked{quest_id: 3480, tracked: true}
  end

  test "ClientQuestSetIgnore: QuestId 15, Ignore 1" do
    {packet, _} = read(ClientQuestSetIgnore, nf_bytes([{8944, 15}, {1, 1}]))
    assert packet == %ClientQuestSetIgnore{quest_id: 8944, ignore: true}

    {packet, _} = read(ClientQuestSetIgnore, nf_bytes([{8944, 15}, {0, 1}]))
    assert packet == %ClientQuestSetIgnore{quest_id: 8944, ignore: false}
  end
end
