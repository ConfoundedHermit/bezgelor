defmodule BezgelorProtocol.ClientOracle.AbilityPacketsTest do
  @moduledoc "Ability book / action set packets (M2), checked against the client's parser."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    ServerAbilityBook,
    ServerAbilityPoints,
    ServerActionSet,
    ServerAmpList,
    ServerCooldownList,
    ServerItemAdd
  }

  # Level 1 Warrior: Relentless Strikes, Rampage, Kick (Spell4Base ids)
  @las %{0 => 18309, 1 => 37968, 2 => 38017}

  test "ServerAbilityBook" do
    spells =
      for base <- [18309, 37968, 38017], spec <- 0..3 do
        %{spell4_base_id: base, tier: 1, spec_index: spec}
      end ++ [%{spell4_base_id: 35927, tier: 1, spec_index: 0}]

    assert :ok =
             ClientOracle.accepts?(
               :server_ability_book,
               ClientOracle.encode(ServerAbilityBook, %ServerAbilityBook{spells: spells})
             )
  end

  test "ServerAbilityPoints" do
    packet = %ServerAbilityPoints{ability_points: 42, total_ability_points: 42}

    assert :ok =
             ClientOracle.accepts?(
               :server_ability_points,
               ClientOracle.encode(ServerAbilityPoints, packet)
             )
  end

  test "ServerActionSet with three abilities and 45 empty slots" do
    packet = %ServerActionSet{spec_index: 0, unlocked: 1, spells: @las}

    assert :ok =
             ClientOracle.accepts?(
               :server_action_set,
               ClientOracle.encode(ServerActionSet, packet)
             )
  end

  test "ServerAmpList (empty and populated)" do
    for amps <- [[], [101, 202, 303]] do
      packet = %ServerAmpList{spec_index: 1, amps: amps}

      assert :ok =
               ClientOracle.accepts?(:server_amp_list, ClientOracle.encode(ServerAmpList, packet))
    end
  end

  test "ServerCooldownList" do
    packet = %ServerCooldownList{
      cooldowns: [
        %{spell_id: 32078, time_remaining_ms: 1500},
        %{spell_id: 36_821, shared_cooldown_id: 229, time_remaining_ms: 8_000}
      ]
    }

    assert :ok =
             ClientOracle.accepts?(
               :server_cooldown_list,
               ClientOracle.encode(ServerCooldownList, packet)
             )
  end

  test "ServerItemAdd for an ability item (Spell4Base id in the Ability location)" do
    packet = %ServerItemAdd{
      guid: 9_000_001,
      item_id: 18309,
      location: :ability,
      bag_index: 0,
      stack_count: 1,
      durability: 0.0
    }

    assert :ok =
             ClientOracle.accepts?(:server_item_add, ClientOracle.encode(ServerItemAdd, packet))
  end

  test "every packet AbilityPackets sends for a level 1 Warrior" do
    for {opcode, payload} <-
          BezgelorProtocol.AbilityPackets.initial_packets(%{id: 1, class: 1, level: 1}) do
      assert {^opcode, :ok} = {opcode, ClientOracle.accepts?(opcode, payload)}
    end
  end

  test "the recall spells' ability items (slots 500-502) and the Recall refresh spell update" do
    alias BezgelorProtocol.AbilityPackets
    alias BezgelorProtocol.Packets.World.ServerSpellUpdate

    for {base, index} <- Enum.with_index(AbilityPackets.system_abilities()) do
      packet = %ServerItemAdd{
        guid: 9_000_500 + index,
        item_id: base,
        location: :ability,
        bag_index: AbilityPackets.system_slot(index),
        stack_count: 1,
        durability: 0.0
      }

      payload = ClientOracle.encode(ServerItemAdd, packet)
      assert :ok = ClientOracle.accepts?(:server_item_add, payload)

      assert {:error, _} =
               ClientOracle.accepts?(
                 :server_item_add,
                 binary_part(payload, 0, byte_size(payload) - 2)
               )
    end

    refresh = %ServerSpellUpdate{spell4_base_id: AbilityPackets.recall_bind_base(), tier_index: 1}

    assert :ok =
             ClientOracle.accepts?(
               :server_spell_update,
               ClientOracle.encode(ServerSpellUpdate, refresh)
             )
  end

  test "ServerSpellUpdate, accepted whole and rejected when cut short" do
    payload =
      ClientOracle.encode(
        BezgelorProtocol.Packets.World.ServerSpellUpdate,
        %BezgelorProtocol.Packets.World.ServerSpellUpdate{spell4_base_id: 38017, tier_index: 1}
      )

    # 18 + 4 + 3 + 1 bits
    assert byte_size(payload) == 4
    assert :ok = ClientOracle.accepts?(:server_spell_update, payload)
    assert {:error, _} = ClientOracle.accepts?(:server_spell_update, binary_part(payload, 0, 3))
  end

  test "a Warrior reaching level 5 from 1 gains abilities, each a parsable item and spell update" do
    character = %{id: 1, class: 1, level: 5}
    {new, packets} = BezgelorProtocol.AbilityPackets.level_up_packets(character, 1)

    assert new != []
    assert new -- BezgelorProtocol.AbilityPackets.abilities(character) == []
    assert length(packets) == 2 * length(new)

    for {opcode, payload} <- packets,
        do: assert({^opcode, :ok} = {opcode, ClientOracle.accepts?(opcode, payload)})

    # Nothing new without a level gained.
    assert {[], []} = BezgelorProtocol.AbilityPackets.level_up_packets(character, 5)
  end

  test "ServerAbilityRemove: the client reads the Ability location and the slot it empties" do
    packet = %BezgelorProtocol.Packets.World.ServerAbilityRemove{bag_index: 37}
    payload = ClientOracle.encode(BezgelorProtocol.Packets.World.ServerAbilityRemove, packet)

    # 9 + 32 bits
    assert byte_size(payload) == 6
    assert :ok = ClientOracle.accepts?(:server_ability_remove, payload)
    assert {:error, _} = ClientOracle.accepts?(:server_ability_remove, binary_part(payload, 0, 5))

    # The handler (0x1403b7e80) empties the Ability slot at the struct's offset 4.
    {:ok, %{struct: struct}} = ClientOracle.unpack(:server_ability_remove, payload)
    <<location::little-32, index::little-32, _::binary>> = Base.decode16!(struct, case: :mixed)
    assert {location, index} == {4, 37}
  end

  test "the abilities an AMP takes away leave their Ability slot and are unlearned in every set" do
    character = %{id: 1, class: 1, level: 25}
    packets = BezgelorProtocol.AbilityPackets.removal_packets(character, [{12, 21806}])
    assert [{:server_ability_remove, remove}, {:server_spell_update, update}] = packets
    assert :ok = ClientOracle.accepts?(:server_ability_remove, remove)
    assert :ok = ClientOracle.accepts?(:server_spell_update, update)

    # The handler (0x1403b9410) reads the base at offset 0, the set index at 5 and the activated
    # flag at 8: not activated, set index 4 unlearns the ability in every set (0x1403baea0).
    {:ok, %{struct: struct}} = ClientOracle.unpack(:server_spell_update, update)

    <<base::little-32, _tier, spec, _pad::binary-size(2), activated::little-32, _::binary>> =
      Base.decode16!(struct, case: :mixed)

    assert {base, spec, activated} == {21806, 4, 0}
  end
end
