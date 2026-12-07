defmodule BezgelorProtocol.Packets.World.ServerSpellCooldownStart do
  @moduledoc """
  ServerSpellCooldownStart (0x0804): a spell went on cooldown.

  `Cooldown`: Type(3), SpellId(18), TypeId uint32, TimeRemaining uint32 (ms).
  Type 1 is personal (TypeId = Spell4 id). Type 2 is shared (TypeId = the
  SpellCoolDown group); SpellId is the Spell4 that started it in either case.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct spell4_id: 0, time_remaining_ms: 0, shared_cooldown_id: nil

  @impl true
  def opcode, do: :server_spell_cooldown_start

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {type, id} = if p.shared_cooldown_id, do: {2, p.shared_cooldown_id}, else: {1, p.spell4_id}

    {:ok,
     writer
     |> PacketWriter.write_bits(type, 3)
     |> PacketWriter.write_bits(p.spell4_id, 18)
     |> PacketWriter.write_uint32(id)
     |> PacketWriter.write_uint32(p.time_remaining_ms)}
  end
end
