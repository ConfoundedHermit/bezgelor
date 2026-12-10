defmodule BezgelorWorld.Combat.DelayedMultiHealTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @healer_id 3_421
  @ally_id 3_422
  @healing_torrent 39_116
  @heal_row 85_067
  @severity 0.3
  @origin {1_000.0, 10.0, 1_000.0}
  @yaw 1.5

  setup do
    {zone, world} = start_zone()
    {x, y, z} = ally_position = ahead(@origin, @yaw, 24.0)

    healer =
      enter_player(zone, @healer_id, class: 7, level: 50, position: @origin, yaw: @yaw)

    ally = enter_player(zone, @ally_id, class: 4, level: 50, position: ally_position)
    enemy = spawn_creature(world, {x, y, z + 25.0})

    # Only the ally is on the threat table. The enemy must not attack during the test.
    :ok =
      Instance.update_creature(zone, enemy, fn creature ->
        creature |> Map.put(:script_flags, %{stationary: true}) |> Map.put(:auto_attack, false)
      end)

    :ok = Instance.creature_enter_combat(zone, enemy, ally)
    assert eventually(fn -> MapSet.member?(zone_state(zone).players_in_combat, ally) end)
    assert Map.has_key?(creature(zone, enemy).ai.threat_table, ally)
    refute Map.has_key?(creature(zone, enemy).ai.threat_table, healer)

    :ok =
      Instance.update_entity(zone, healer, fn entity ->
        Map.put(entity, :properties, %{
          29 => 0.0,
          102 => 0.0,
          112 => @severity,
          132 => 1.0,
          154 => 1.0
        })
      end)

    %{
      zone: zone,
      healer: healer,
      ally: ally,
      enemy: enemy,
      max_health: player(zone, ally).max_health
    }
  end

  test "damage in flight lets Healing Torrent's successful Multi-Heal restore health", ctx do
    assert {{primary, 0}, {bonus, 0}} = heal_after_health_change(ctx, 1, 5_000)
    assert primary > 100
    assert bonus > 0
  end

  test "healing in flight caps Healing Torrent and its threat, and reports the bonus as overheal",
       ctx do
    assert {{100, excess}, {0, bonus_overheal}} = heal_after_health_change(ctx, 5_000, 100)

    assert excess > 0
    assert bonus_overheal > 0
  end

  test "the primary heal reports its impact amount before finish without a Multi-Heal", ctx do
    %{zone: zone, healer: healer, ally: ally, enemy: enemy, max_health: cap} = ctx

    :ok =
      Instance.update_entity(zone, healer, fn entity ->
        put_in(entity.properties[154], 0.0)
      end)

    {go, packets} = cast_after_health_change(ctx, 1, 100)

    assert {100, excess} = primary_feedback(packets, go.server_unique_id, ally)
    assert excess > 0
    assert heal_logs(packets, healer, ally) == []
    assert player(zone, ally).health == cap
    assert creature(zone, enemy).ai.threat_table[healer] == 100
  end

  test "a skipped heal impact still lets the cast finish", ctx do
    %{zone: zone, healer: healer, ally: ally, max_health: cap} = ctx
    {go, packets} = cast_after_health_change(ctx, 1, cap)

    assert feedback_packets(packets, go.server_unique_id, ally) == [:finish]
    assert heal_logs(packets, healer, ally) == []
    assert player(zone, ally).health == 0
  end

  defp heal_after_health_change(ctx, missing_at_launch, missing_at_impact) do
    %{zone: zone, healer: healer, ally: ally, enemy: enemy, max_health: cap} = ctx
    {go, packets} = cast_after_health_change(ctx, missing_at_launch, missing_at_impact)
    {primary, primary_overheal} = primary_feedback(packets, go.server_unique_id, ally)

    # The stock client builds the primary log from the announce, so only the bonus has a log packet.
    assert [{13, bonus, bonus_overheal}] = heal_logs(packets, healer, ally)

    primary_roll = primary + primary_overheal
    assert bonus + bonus_overheal == round(primary_roll * @severity)
    assert primary == min(primary_roll, missing_at_impact)
    assert bonus == min(round(primary_roll * @severity), missing_at_impact - primary)
    assert player(zone, ally).health == cap - missing_at_impact + primary + bonus
    assert creature(zone, enemy).ai.threat_table[healer] == primary + bonus
    {{primary, primary_overheal}, {bonus, bonus_overheal}}
  end

  defp cast_after_health_change(ctx, missing_at_launch, missing_at_impact) do
    %{zone: zone, healer: healer, ally: ally, max_health: cap} = ctx
    set_player_health(zone, ally, cap - missing_at_launch)
    flush_sent()
    cast(zone, healer, {:spell4, @healing_torrent}, ally)

    assert_receive {:sent, @healer_id, :server_spell_go, data}, 3_000
    set_player_health(zone, ally, cap - missing_at_impact)
    go = SpellPacketDecode.go(data)

    assert %{effects: [%{spell4_effect_id: @heal_row, damage: nil}]} =
             Enum.find(go.targets, &(&1.unit_id == ally))

    {go, collect(1_300, @healer_id)}
  end

  defp primary_feedback(packets, cast_id, ally) do
    # The client's cast must still exist when the heal result arrives.
    assert [
             %{
               spell4_effect_id: @heal_row,
               results: [
                 %{adjusted_damage: amount, overkill_amount: overheal, additional_results: []}
               ]
             },
             :finish
           ] = feedback_packets(packets, cast_id, ally)

    {amount, overheal}
  end

  defp feedback_packets(packets, cast_id, ally) do
    Enum.flat_map(packets, fn
      {:server_spell_effect_result_announce, <<^cast_id::little-32, _::binary>> = data} ->
        result = SpellPacketDecode.effect_result_announce(data)
        if result.target_id == ally, do: [result], else: []

      {:server_spell_finish, <<^cast_id::little-32>>} ->
        [:finish]

      _ ->
        []
    end)
  end

  defp heal_logs(packets, healer, ally) do
    for {:server_combat_log, payload} <- packets,
        {:ok, type, reader} <- [PacketReader.read_bits(PacketReader.new(payload), 6)],
        type in [12, 13],
        {:ok, amount, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, overheal, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, _, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, 10, reader} <- [PacketReader.read_bits(reader, 8)],
        {:ok, ^healer, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, ^ally, reader} <- [PacketReader.read_uint32(reader)],
        {:ok, @healing_torrent, _reader} <- [PacketReader.read_bits(reader, 18)] do
      {type, amount, overheal}
    end
  end
end
