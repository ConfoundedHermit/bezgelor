defmodule BezgelorProtocol.Packets.World.ServerSpellUpdateEffectDuration do
  @moduledoc """
  ServerSpellUpdateEffectDuration (0x0812): update the remaining milliseconds
  of an existing cast effect on one target.

  The client looks up the cast, target and effect before applying the update
  (build 16042, 0x1403EE2F6 and 0x14053F620).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct server_unique_id: 0, spell_effect_unique_id: 0, time_remaining: 0, target_unit_id: 0

  @impl true
  def opcode, do: :server_spell_update_effect_duration

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint32(p.server_unique_id)
     |> PacketWriter.write_uint32(p.spell_effect_unique_id)
     |> PacketWriter.write_uint32(p.time_remaining)
     |> PacketWriter.write_uint32(p.target_unit_id)}
  end
end
