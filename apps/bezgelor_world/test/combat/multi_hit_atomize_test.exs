defmodule BezgelorWorld.Combat.MultiHitAtomizeTest do
  @moduledoc """
  A Multi-Hit lights Atomize in a real zone instance: the Medic's "On Start" passive 52081 casts
  the Fluff 54913 (Atomize's cast prerequisite 22952) on trigger 251, while Atomize is on the
  action set (the proc's holder condition 23997).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @pos {1000.0, 10.0, 1000.0}
  @discharge 38_201
  @atomize 25_692
  @atomize_prerequisite 22_952
  @prereq_caster_cast 0x97
  @medic_start 52_081
  @fluff 54_913

  setup do
    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Application.put_env(:bezgelor_world, :innate_passives, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, false) end)
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}

  # A level 50 Medic with `actions` on the bar, every hit a Multi-Hit, and a creature in front.
  defp medic(ctx, id, actions) do
    BezgelorWorld.Ability.Persistence.reset(id)
    player = enter_player(ctx.zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0), health: 50_000_000, level: 50)

    eventually(
      fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == @medic_start)) end,
      5_000,
      "the Medic's On Start passive never went on"
    )

    Instance.spec_request(
      ctx.zone,
      player,
      {:changes,
       %ClientRequestActionSetChanges{actions: actions, action_set_index: 0, action_tiers: [], amps: []}}
    )

    :ok =
      Instance.update_entity(ctx.zone, player, fn e ->
        Map.put(e, :properties, %{154 => 1.0})
      end)

    view(creature, zone_state(ctx.zone).player_info[player].connection)
    Instance.set_target(ctx.zone, player, creature)
    {player, creature}
  end

  defp started(player, ms) do
    for {:server_spell_start, data} <- collect(ms), {spell4, ^player} <- [start_of(data)], do: spell4
  end

  defp start_of(data) do
    r = PacketReader.new(data)
    {:ok, _id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {spell4, caster}
  end

  defp cast_result_of(data) do
    reader = PacketReader.new(data)
    {:ok, client_id, reader} = PacketReader.read_uint32(reader)
    {:ok, spell4, reader} = PacketReader.read_bits(reader, 18)
    {:ok, result, _reader} = PacketReader.read_bits(reader, 9)
    {client_id, spell4, result}
  end

  test "Atomize is refused before Discharge's Multi-Hit and starts once the Fluff is on the Medic", ctx do
    {player, creature} = medic(ctx, 811, [@atomize, @discharge])
    assert {:ok, %{id: atomize}} = Store.get_spell4_for_tier(@atomize, 1)
    assert %{prerequisiteIdCasterCast: @atomize_prerequisite} = Store.get_spell4_casting(atomize)

    flush_sent()
    cast(ctx.zone, player, @atomize, creature, 1)
    assert_receive {:sent, 811, :server_spell_cast_result, rejected}, 2_500
    assert cast_result_of(rejected) == {1, atomize, @prereq_caster_cast}

    cast(ctx.zone, player, @discharge, creature, 2)

    eventually(fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == @fluff)) end)

    cast(ctx.zone, player, @atomize, creature, 3)
    spells = started(player, 2_500)
    assert @fluff in spells
    assert atomize in spells
  end

  test "without Atomize on the bar no Fluff is cast", ctx do
    {player, creature} = medic(ctx, 812, [@discharge])
    before = creature(ctx.zone, creature).entity.health
    flush_sent()
    cast(ctx.zone, player, @discharge, creature)
    refute @fluff in started(player, 2_500)
    assert creature(ctx.zone, creature).entity.health < before
  end
end
