defmodule BezgelorProtocol.Packets.World.ClientQuestRetry do
  @moduledoc """
  ClientQuestRetry (0x0365): retry a failed quest.

  Layout (NexusForever `ClientQuestRetry`): `quest_id` 15 bits.
  """
  @behaviour BezgelorProtocol.Packet.Readable

  alias BezgelorProtocol.PacketReader

  @type t :: %__MODULE__{quest_id: non_neg_integer()}

  defstruct quest_id: 0

  @impl true
  def opcode, do: :client_quest_retry

  @impl true
  def read(reader) do
    with {:ok, quest_id, reader} <- PacketReader.read_bits(reader, 15) do
      {:ok, %__MODULE__{quest_id: quest_id}, reader}
    end
  end
end
