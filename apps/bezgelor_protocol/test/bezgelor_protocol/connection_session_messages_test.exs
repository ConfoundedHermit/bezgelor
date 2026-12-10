defmodule BezgelorProtocol.ConnectionSessionMessagesTest do
  @moduledoc "Session updates the zone instance sends a player's connection."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorCrypto.PacketCrypt
  alias BezgelorProtocol.{AbilityPackets, Connection, Framing, Opcode}
  alias BezgelorProtocol.Handler.CastSpellHandler
  alias BezgelorProtocol.Packets.World.{ServerAbilityRemove, ServerSpellUpdate}

  defmodule RecordingTransport do
    def send(socket, data) do
      Kernel.send(socket, {:wire, data})
      :ok
    end
  end

  test "casts use the zone's updated Ability slots without changing mount slots" do
    ref = make_ref()

    state = %{
      session_data: %{
        map_entry_ref: ref,
        abilities: [18309, nil, 37968, 38017],
        mount_abilities: [456]
      }
    }

    slots = [18309, 21806, 37968, nil]

    assert {:noreply, %{session_data: session}} =
             Connection.handle_info({:ability_slots_changed, ref, slots, []}, state)

    assert session.abilities == slots
    assert CastSpellHandler.ability_at(session, 1) == 21806
    assert CastSpellHandler.ability_at(session, 2) == 37968
    assert CastSpellHandler.ability_at(session, 3) == nil
    assert CastSpellHandler.ability_at(session, 256) == 456
  end

  test "the connection discards both the slot update and packets from an earlier map entry" do
    ref = make_ref()
    old_ref = make_ref()

    state = %Connection{
      state: :authenticated,
      connection_type: :world,
      socket: self(),
      transport: RecordingTransport,
      encryption: PacketCrypt.new(42),
      session_data: %{map_entry_ref: ref, abilities: [18309, 21806, 37968]}
    }

    packets = [
      AbilityPackets.encode(%ServerAbilityRemove{bag_index: 1}),
      AbilityPackets.encode(%ServerSpellUpdate{
        spell4_base_id: 21806,
        tier_index: 0,
        activated: false
      })
    ]

    assert {:noreply, ^state} =
             Connection.handle_info(
               {:ability_slots_changed, old_ref, [18309, 37968, nil], packets},
               state
             )

    refute_received {:wire, _}
    assert CastSpellHandler.ability_at(state.session_data, 1) == 21806

    assert {:noreply, ^state} =
             Connection.handle_info({:ability_slots_changed, nil, nil, packets}, state)

    refute_received {:wire, _}

    slots = [18309, nil, 37968]
    assert :ok = Connection.update_ability_slots(self(), ref, slots, packets)
    assert_received {:ability_slots_changed, ^ref, ^slots, ^packets} = message
    assert {:noreply, %{session_data: session}} = Connection.handle_info(message, state)
    assert CastSpellHandler.ability_at(session, 1) == nil

    wrapper = Opcode.to_integer(:server_realm_encrypted)

    for {opcode, payload} <- packets do
      assert_received {:wire, frame}

      assert {:ok, [{^wrapper, <<_size::little-32, encrypted::binary>>}], <<>>} =
               Framing.parse_packets(frame)

      assert {:ok, <<inner::little-16, ^payload::binary>>} =
               PacketCrypt.decrypt(state.encryption, encrypted)

      assert inner == Opcode.to_integer(opcode)
    end

    refute_received {:wire, _}
  end

  # The day-one Exile runs of 2026-10-22: a character that reached level 6 in Algoroc was
  # refused the level 6 training teleporters as level 5, its level at world entry.
  test "a level gained in play replaces the level of the character loaded at world entry" do
    state = %{session_data: %{character: %{id: 7, name: "Zala", level: 5}}}

    assert {:noreply, %{session_data: %{character: %{id: 7, name: "Zala", level: 6}}}} =
             Connection.handle_info({:level_changed, 6}, state)

    # Not in the world (no character): nothing to update.
    assert {:noreply, %{session_data: %{}}} =
             Connection.handle_info({:level_changed, 6}, %{session_data: %{}})
  end

  test "the unit a player controls (a dead player's ghost), then its own again" do
    state = %{session_data: %{entity_guid: 0x2000_0001}}
    {:noreply, state} = Connection.handle_info({:control_unit, 0x6000_0001}, state)
    assert state.session_data.control_guid == 0x6000_0001
    {:noreply, state} = Connection.handle_info({:control_unit, nil}, state)
    assert state.session_data.control_guid == nil
  end
end
