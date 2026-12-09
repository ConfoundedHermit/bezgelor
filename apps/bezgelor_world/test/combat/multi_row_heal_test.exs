defmodule BezgelorWorld.Combat.MultiRowHealTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @medic_id 3_451
  @ally_id 3_452
  @extricate 59_850
  @severity 0.3
  @origin {1_000.0, 10.0, 1_000.0}
  @yaw 1.5

  setup do
    {zone, world} = start_zone()
    {x, y, z} = ally_position = ahead(@origin, @yaw, 10.0)
    medic = enter_player(zone, @medic_id, class: 4, level: 50, position: @origin, yaw: @yaw)
    ally = enter_player(zone, @ally_id, class: 7, level: 50, position: ally_position)
    enemy = spawn_creature(world, {x, y, z + 25.0})

    :ok =
      Instance.update_creature(zone, enemy, fn creature ->
        creature |> Map.put(:script_flags, %{stationary: true}) |> Map.put(:auto_attack, false)
      end)

    :ok = Instance.creature_enter_combat(zone, enemy, ally)
    assert eventually(fn -> Map.has_key?(creature(zone, enemy).ai.threat_table, ally) end)
    refute Map.has_key?(creature(zone, enemy).ai.threat_table, medic)

    :ok =
      Instance.update_entity(zone, medic, fn entity ->
        Map.put(entity, :properties, %{
          13 => 1_000.0,
          29 => 0.0,
          102 => 0.0,
          112 => @severity,
          132 => 1.0,
          154 => 1.0
        })
      end)

    %{zone: zone, medic: medic, ally: ally, enemy: enemy}
  end

  test "rank-5 Extricate only counts the first row when its primary heal fills the ally", ctx do
    assert {100, 0} = assert_heals_once(ctx, 100)
  end

  test "rank-5 Extricate also deducts the first row's effective Multi-Heal before the later row",
       ctx do
    {primary, bonus} = assert_heals_once(ctx, 1_700)
    assert primary > 0
    assert bonus > 0
  end

  defp assert_heals_once(ctx, missing) do
    %{zone: zone, medic: medic, ally: ally, enemy: enemy} = ctx
    cap = player(zone, ally).max_health
    set_player_health(zone, ally, cap - missing)
    flush_sent()
    cast(zone, medic, {:spell4, @extricate}, ally)
    logs = heal_logs(medic, ally)

    assert player(zone, ally).health == cap
    assert creature(zone, enemy).ai.threat_table[medic] == missing

    assert [{12, primary, over}, {13, bonus, extra_over}, {12, 0, later}, {13, 0, later_extra}] =
             logs

    assert primary + bonus == missing
    assert bonus + extra_over == round((primary + over) * @severity)
    assert later > 0
    assert later_extra == round(later * @severity)
    {primary, bonus}
  end

  defp heal_logs(medic, ally) do
    for {:server_combat_log, payload} <- collect(2_000, @medic_id),
        {:ok, type, reader} <- [PacketReader.read_bits(PacketReader.new(payload), 6)],
        type in [12, 13],
        {:ok, amount, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, overheal, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, _, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, 10, reader} <- [PacketReader.read_bits(reader, 8)],
        {:ok, ^medic, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, ^ally, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, @extricate, _reader} <- [PacketReader.read_bits(reader, 18)] do
      {type, amount, overheal}
    end
  end
end
