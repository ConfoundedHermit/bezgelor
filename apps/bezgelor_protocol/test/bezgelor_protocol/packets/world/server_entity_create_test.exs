defmodule BezgelorProtocol.Packets.World.ServerEntityCreateTest do
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorProtocol.{PacketReader, PacketWriter}

  defp creature_state(spawn_def \\ %{}) do
    %{
      entity: %BezgelorCore.Entity{
        guid: 0x4000_0001,
        type: :creature,
        level: 3,
        position: {91.0, -850.0, -470.0},
        rotation: {1.5, 0.0, 0.0},
        health: 100,
        max_health: 100,
        creature_id: 73416,
        faction: 219
      },
      template: %{display_info: 29333, max_health: 100, level: 3},
      spawn_def: Map.merge(%{entity_type: 0, faction1: 219, faction2: 219}, spawn_def)
    }
  end

  # Read up to the initial movement commands and return their ids.
  defp command_ids(packet), do: Enum.map(commands(packet), &elem(&1, 0))

  # The initial movement commands as `{id, [values]}`.
  defp commands(packet) do
    {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
    r = PacketReader.new(PacketWriter.to_binary(writer))

    {r, _} = bits(r, [32, 6, 18, 8, 8])
    {:ok, stat_count, r} = PacketReader.read_bits(r, 5)

    r =
      Enum.reduce(1..stat_count//1, r, fn _, r ->
        {:ok, _stat, r} = PacketReader.read_bits(r, 5)
        {:ok, type, r} = PacketReader.read_bits(r, 2)
        {r, _} = bits(r, if(type == 2, do: [32, 32], else: [32]))
        r
      end)

    {r, _} = bits(r, [32])
    {:ok, count, r} = PacketReader.read_bits(r, 5)

    {ids, _r} =
      Enum.map_reduce(1..count, r, fn _, r ->
        {:ok, id, r} = PacketReader.read_bits(r, 5)

        widths =
          case id do
            1 -> [32]
            2 -> [32, 32, 32, 1]
            8 -> [16, 16, 16, 1]
            10 -> [1]
            11 -> [16, 16, 16, 1]
            13 -> [1]
            14 -> [32, 32, 32, 1]
            22 -> [16, 1]
            24 -> [32]
            26 -> [1]
            27 -> [32]
            29 -> [1]
          end

        {r, values} = bits(r, widths)
        {{id, Enum.reverse(values)}, r}
      end)

    ids
  end

  defp bits(r, widths) do
    Enum.reduce(widths, {r, []}, fn w, {r, acc} ->
      {:ok, v, r} = PacketReader.read_bits(r, w)
      {r, [v | acc]}
    end)
  end

  describe "from_creature/1" do
    test "uses NexusForever's initial commands, letting the client derive state and mode" do
      packet = ServerEntityCreate.from_creature(creature_state())
      assert packet.initial_commands == :client_defaults

      # Platform, Position, VelocityDefaults, MoveDefaults, Rotation, Scale,
      # StateDefault (26, not SetState(0) which leaves units floating), ModeDefault
      assert command_ids(packet) == [1, 2, 10, 13, 14, 22, 26, 29]
    end

    # Iruki Boldbeard (67663): Creature2 flags 0x1886 (0x1000 hover), an Eeklu model with only
    # hover animations (Default_Hover_Death, no Default_Death).
    test "a hover creature (Creature2 flag 0x1000) is created in hover mode: SetMode 2, not ModeDefault" do
      state = Map.put(creature_state(), :creature_row, %{flags: 0x1886, creature2ArcheTypeId: 17})
      packet = ServerEntityCreate.from_creature(state)

      assert command_ids(packet) == [1, 2, 10, 13, 14, 22, 26, 27]
      assert List.last(commands(packet)) == {27, [2]}
    end

    test "objects and swimmers with flag 0x1000, and ground creatures, keep ModeDefault" do
      for row <- [
            %{flags: 0x1000, creature2ArcheTypeId: 29},
            %{flags: 0x1200, creature2ArcheTypeId: 17},
            %{flags: 0x4886, creature2ArcheTypeId: 17}
          ] do
        packet = ServerEntityCreate.from_creature(Map.put(creature_state(), :creature_row, row))
        assert List.last(command_ids(packet)) == 29, inspect(row)
      end
    end

    test "the hover mode can be turned off (:hover_creature_mode false)" do
      Application.put_env(:bezgelor_world, :hover_creature_mode, false)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :hover_creature_mode) end)

      state = Map.put(creature_state(), :creature_row, %{flags: 0x1886, creature2ArcheTypeId: 17})
      assert List.last(command_ids(ServerEntityCreate.from_creature(state))) == 29
    end

    test "the explicit initial commands (players) are unchanged" do
      # (a NonPlayer model so the test reader can skip it)
      packet = %ServerEntityCreate{entity_type: 0, creature_id: 1}
      assert packet.initial_commands == :explicit
      assert command_ids(packet) == [1, 2, 8, 11, 14, 22, 24, 27]
    end

    test "vendors get HasInteractionPrereq so the client shows them as vendors" do
      assert ServerEntityCreate.from_creature(creature_state(%{vendor: true})).create_flags == 0x04
      assert ServerEntityCreate.from_creature(creature_state()).create_flags == 0
    end

    test "a harvest node is not offered as a vendor (#1737)" do
      node = creature_state(%{entity_type: ServerEntityCreate.harvest_unit_type()})
      assert Bitwise.band(ServerEntityCreate.from_creature(node).create_flags, 0x04) == 0
    end

    test "sends both spawn factions" do
      packet = ServerEntityCreate.from_creature(creature_state(%{faction1: 174, faction2: 166}))
      assert {packet.faction1, packet.faction2} == {174, 166}
    end

    test "uses the spawn's captured stats except health and shield" do
      overrides = [
        %{stat_id: 0, value: 51_803_840.0},
        %{stat_id: 10, value: 50.0},
        %{stat_id: 12, value: 1.0},
        %{stat_id: 14, value: 4745.0},
        %{stat_id: 15, value: 1.0},
        %{stat_id: 20, value: 46_024_420.0}
      ]

      packet = ServerEntityCreate.from_creature(creature_state(%{stat_overrides: overrides}))
      stats = Map.new(packet.stats, fn {id, type, value} -> {id, {type, value}} end)

      assert stats[0] == {0, 100}
      assert stats[10] == {0, 50.0}
      # StandState is a Data stat
      assert stats[12] == {2, 1.0}
      assert stats[14] == {0, 4745.0}
      assert stats[15] == {0, 1.0}
      refute Map.has_key?(stats, 20)
      # still decodes
      assert length(command_ids(packet)) == 8
    end

    test "a creature whose script set its interrupt armor is created with the maximum (property 44)" do
      plain = ServerEntityCreate.from_creature(creature_state(%{stat_overrides: [%{stat_id: 21, value: 2.0}]}))
      assert plain.properties == [{7, 100.0, 100.0}]

      for max <- [3, 0, -1] do
        set = ServerEntityCreate.from_creature(creature_state(%{interrupt_armor_max: max}))
        assert set.properties == [{7, 100.0, 100.0}, {44, max / 1.0, max / 1.0}]
        # still decodes
        assert length(command_ids(set)) == 8
      end
    end

    test "a spawn with an ActivePropId writes WorldPlacement type 1 (the unit replaces a prop of the client's world)" do
      plain = ServerEntityCreate.from_creature(creature_state(%{entity_type: 10}))
      bound = ServerEntityCreate.from_creature(creature_state(%{entity_type: 10, active_prop_id: 4_435_923}))

      assert plain.active_prop_id == 0
      assert bound.active_prop_id == 4_435_923

      size = fn packet ->
        {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
        writer |> PacketWriter.flush_bits() |> PacketWriter.to_binary() |> byte_size()
      end

      # 77 more bits than a placement of type 0 (3 bits): 10 bytes or 9, whatever the padding.
      assert size.(bound) - size.(plain) in [9, 10]
    end
  end
end
