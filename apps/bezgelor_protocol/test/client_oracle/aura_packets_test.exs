defmodule BezgelorProtocol.ClientOracle.AuraPacketsTest do
  @moduledoc "Crowd-control and buff packets, checked against the client's parser."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    ServerEntityCCStateRemove,
    ServerEntityCCStateSet,
    ServerEntityCCTetherUnit,
    ServerEntityStatUpdateInteger,
    ServerPetDespawned,
    ClientPet,
    ServerPetSpawned,
    ServerPetStanceChanged,
    ServerSpellBuffRemove,
    ServerSpellBuffsUpdate,
    ServerSpellUpdateEffectDuration
  }

  defp check(opcode, module, packet) do
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(opcode, payload)
    assert {:error, _} = ClientOracle.accepts?(opcode, binary_part(payload, 0, byte_size(payload) - 1))
  end

  test "ServerEntityCCStateSet (Knockdown)" do
    check(:server_entity_cc_state_set, ServerEntityCCStateSet, %ServerEntityCCStateSet{
      unit_id: 0x4000_0001,
      cc_type: 8,
      spell_effect_unique_id: 77
    })
  end

  test "ServerEntityCCTetherUnit: one uint32, the unit the Tether is measured from" do
    check(:server_entity_cc_tether_unit, ServerEntityCCTetherUnit, %ServerEntityCCTetherUnit{
      unit_id: 0x4000_0002
    })

    {:ok, %{struct: hex}} =
      ClientOracle.unpack(
        :server_entity_cc_tether_unit,
        ClientOracle.encode(ServerEntityCCTetherUnit, %ServerEntityCCTetherUnit{
          unit_id: 0x4000_0002
        })
      )

    assert <<0x4000_0002::little-32, _::binary>> = Base.decode16!(hex, case: :mixed)
  end

  test "ServerEntityCCStateRemove" do
    check(:server_entity_cc_state_remove, ServerEntityCCStateRemove, %ServerEntityCCStateRemove{
      unit_id: 0x4000_0001,
      cc_type: 8,
      spell_cast_unique_id: 12,
      spell_effect_unique_id: 77
    })
  end

  test "ServerSpellUpdateEffectDuration targets one existing effect" do
    packet = %ServerSpellUpdateEffectDuration{
      server_unique_id: 12,
      spell_effect_unique_id: 77,
      time_remaining: 1_500,
      target_unit_id: 0x2000_0001
    }

    payload = ClientOracle.encode(ServerSpellUpdateEffectDuration, packet)
    assert <<12::little-32, 77::little-32, 1_500::little-32, 0x2000_0001::little-32>> = payload

    check(:server_spell_update_effect_duration, ServerSpellUpdateEffectDuration, packet)
  end

  test "ServerSpellBuffRemove" do
    check(:server_spell_buff_remove, ServerSpellBuffRemove, %ServerSpellBuffRemove{
      server_unique_id: 12,
      targets: [0x4000_0001, 0x2000_0001]
    })
  end

  test "ServerSpellBuffsUpdate (a stack count)" do
    check(:server_spell_buffs_update, ServerSpellBuffsUpdate, %ServerSpellBuffsUpdate{
      buffs: [
        %{server_unique_id: 12, target_id: 0x2000_0001, count: 2},
        %{server_unique_id: 13, target_id: 0x4000_0001, count: 5}
      ]
    })

    # Each buff is three uint32: the client reads a 12-byte element.
    payload = ClientOracle.encode(ServerSpellBuffsUpdate, %ServerSpellBuffsUpdate{buffs: [%{server_unique_id: 1, target_id: 2, count: 3}]})
    assert <<1::little-32, 1::little-32, 2::little-32, 3::little-32>> = payload
  end

  test "ServerEntityStatUpdateInteger: interrupt armor (Stat 21)" do
    check(:server_entity_stat_update_integer, ServerEntityStatUpdateInteger, %ServerEntityStatUpdateInteger{
      unit_id: 0x4000_0001,
      stat: 21,
      value: 2
    })
  end

  test "ServerPetStanceChanged: the pet and its stance (one bit per stance)" do
    check(:server_pet_stance_changed, ServerPetStanceChanged, %ServerPetStanceChanged{
      pet_unit_id: 0x4000_0099,
      stance: 16
    })
  end

  # The client's pack functions (0x1400898b0 ClientPetSetStance; 0x14007ec70 for both pet bar
  # button messages) write what our readers take back.
  test "ClientPetSetStance and the pet bar button messages read back from the client's pack" do
    assert {:ok, payload, 37} =
             ClientOracle.pack(:client_pet_set_stance, <<0x4000_0099::little-32, 8::little-32>>)

    assert {:ok, %{pet_unit_id: 0x4000_0099, stance: 8}} =
             ClientPet.read(:client_pet_set_stance, payload)

    for opcode <- [:client_pet_command, :client_pet_bar_command] do
      assert {:ok, payload, 64} = ClientOracle.pack(opcode, <<3::little-32, 11::little-32>>)
      assert {:ok, %{bar: 3, button: 11}} = ClientPet.read(opcode, payload)
    end
  end

  test "ServerPetSpawned and ServerPetDespawned" do
    check(:server_pet_spawned, ServerPetSpawned, %ServerPetSpawned{
      pet_unit_id: 0x4000_0099,
      summoning_spell4_id: 42814,
      valid_stances: 0,
      stance: 0
    })

    check(:server_pet_despawned, ServerPetDespawned, %ServerPetDespawned{pet_unit_id: 0x4000_0099})
  end

  test "a class pet (ServerEntityCreate, entity type 24, PetEntityModel)" do
    state = %{
      entity: %BezgelorCore.Entity{
        guid: 0x4000_0099,
        type: :creature,
        name: "Artillerybot",
        level: 4,
        position: {91.0, -850.0, -470.0},
        rotation: {1.5, 0.0, 0.0},
        health: 100,
        max_health: 100,
        creature_id: 59846,
        faction: 166
      },
      template: %{display_info: 0, max_health: 100, level: 4, faction: :exile},
      ai: BezgelorCore.AI.new({91.0, -850.0, -470.0}, wander_enabled: false),
      spawn_def: %{
        entity_type: 24,
        creature_id: 59846,
        faction1: 166,
        faction2: 166,
        pet: %{owner: 0x2000_0001, spell4_id: 42814, expires_at: nil}
      },
      world_id: 426
    }

    packet = BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(state)
    assert packet.entity_type == 24 and packet.owner_id == 0x2000_0001
    check(:server_entity_create, BezgelorProtocol.Packets.World.ServerEntityCreate, packet)
  end

  test "ClientCancelEffect reads the cast's ServerUniqueId" do
    assert {:ok, %{server_unique_id: 77}} = BezgelorProtocol.Handler.CancelEffectHandler.read(<<77::little-32>>)
    assert {:error, _} = BezgelorProtocol.Handler.CancelEffectHandler.read(<<77, 0>>)
  end
end
