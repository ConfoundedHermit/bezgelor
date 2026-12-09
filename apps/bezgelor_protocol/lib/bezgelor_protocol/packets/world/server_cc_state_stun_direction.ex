defmodule BezgelorProtocol.Packets.World.ServerCCStateStunDirection do
  @moduledoc """
  ServerCCStateStunDirection (0x00C4): the direction a stunned player presses to
  break out of the stun (8 bits: 1, 2, 4 or 8, one per direction key). Sent to
  the stunned player just before ServerEntityCCStateSet.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct direction: 1

  @impl true
  def opcode, do: :server_cc_state_stun_direction

  @impl true
  def write(%__MODULE__{direction: direction}, writer),
    do: {:ok, PacketWriter.write_bits(writer, direction, 8)}
end
