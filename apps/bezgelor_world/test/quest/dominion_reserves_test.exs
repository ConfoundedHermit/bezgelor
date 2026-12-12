defmodule BezgelorWorld.Quest.DominionReservesTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @quest 6_440
  @projection 33_665
  @medic 29_057
  @medic_copy 29_400
  @report_at {-2060.2, -909.5, -1013.9}

  test "Create Projection at Gildgrass Manor credits the Field Medic and shows a copy, not the player" do
    id = 74_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 1, 0, 0],
      reset: nil
    })

    scripts =
      for {module, args} <- Registry.lookup(:spell, @projection),
          do: {:spell, [@projection], module, args}

    zone = start_zone(world_id: 22, instance_id: id, scripts: scripts)
    [%{entity: %{guid: medic, position: at}}] = creatures_of(zone, @medic, @report_at, 10.0)

    guid =
      enter(zone, connection(),
        id: id,
        position: @report_at,
        character: [level: 17, class: 4, faction_id: 166]
      )

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @projection,
      target_id: 0,
      client_cast_id: 7,
      confirm_cast: true
    })

    assert %{client_cast_id: 7, server_unique_id: cast} =
             Decode.confirm(await_packet(:server_spell_confirm_cast))

    cooldown = PacketReader.new(await_packet(:server_spell_cooldown_start))
    assert {:ok, 1, cooldown} = PacketReader.read_bits(cooldown, 3)
    assert {:ok, @projection, _} = PacketReader.read_bits(cooldown, 18)

    assert eventually(
             fn ->
               get_in(MemoryStore.dump(id), [:quests, @quest, :objectives]) == [1, 1, 1, 0]
             end,
             2_000
           )

    packets = collect_packets(100)
    refute Enum.any?(packets, &go_for?(&1, cast)), "SpellGo plays the hologram on the caster"

    assert [%{entity: %{guid: copy}}] = creatures_of(zone, @medic_copy, at, 10.0)
    refute copy == medic

    assert [{^copy, 12_398}, {^copy, 12_401}] =
             for(
               {:server_spell_visual_list_add, packet} <- packets,
               {^copy, effect} <- visual_effects(packet),
               do: {copy, effect}
             )

    assert {:ok, ^cast, _} =
             :server_spell_finish
             |> await_packet(5_000)
             |> PacketReader.new()
             |> PacketReader.read_uint32()

    refute Enum.any?(collect_packets(100), &go_for?(&1, cast))
    assert eventually(fn -> creatures_of(zone, @medic_copy, at, 10.0) == [] end, 2_000)
    assert script_errors(zone) == []
  end

  defp go_for?({:server_spell_go, data}, cast), do: Decode.go(data).server_unique_id == cast
  defp go_for?(_packet, _cast), do: false

  defp visual_effects(data) do
    {:ok, count, r} = PacketReader.read_bits(PacketReader.new(data), 32)

    Stream.unfold({count, r}, fn
      {0, _} ->
        nil

      {n, r} ->
        {:ok, _id, r} = PacketReader.read_bits(r, 32)
        {:ok, unit, r} = PacketReader.read_bits(r, 32)
        {:ok, visual, r} = PacketReader.read_bits(r, 17)
        {:ok, _, r} = PacketReader.read_bits(r, 162)
        {{unit, visual}, {n - 1, r}}
    end)
  end
end
