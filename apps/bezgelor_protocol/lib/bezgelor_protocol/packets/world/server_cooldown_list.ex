defmodule BezgelorProtocol.Packets.World.ServerCooldownList do
  @moduledoc """
  ServerCooldownList (0x091B): active spell cooldowns at login.

  ```
  count     : uint32
  cooldowns : [Type(3), SpellId(18), TypeId uint32, TimeRemaining uint32 (ms)] * count
  ```
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.Packets.World.ServerSpellCooldownStart
  alias BezgelorProtocol.PacketWriter

  @type cooldown :: %{
          required(:spell_id) => non_neg_integer(),
          required(:time_remaining_ms) => non_neg_integer(),
          optional(:shared_cooldown_id) => pos_integer()
        }
  @type t :: %__MODULE__{cooldowns: [cooldown()]}

  defstruct cooldowns: []

  @impl true
  def opcode, do: :server_cooldown_list

  @impl true
  def write(%__MODULE__{cooldowns: cooldowns}, writer) do
    writer = PacketWriter.write_uint32(writer, length(cooldowns))

    writer =
      Enum.reduce(cooldowns, writer, fn cd, w ->
        {:ok, w} =
          ServerSpellCooldownStart.write(
            %ServerSpellCooldownStart{
              spell4_id: cd.spell_id,
              time_remaining_ms: cd.time_remaining_ms,
              shared_cooldown_id: Map.get(cd, :shared_cooldown_id)
            },
            w
          )

        w
      end)

    {:ok, writer}
  end
end
