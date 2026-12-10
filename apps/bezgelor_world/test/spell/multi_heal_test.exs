defmodule BezgelorWorld.Spell.MultiHealTest do
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.Caster

  @heal %{id: 10, effectType: 10, targetFlags: 2, dataBits00: 0x3F80_0000, dataBits01: 100}
  @shield %{@heal | id: 118, effectType: 118}
  @spell %{id: 200_000}
  @root 200_001
  @source %{spell4_id: @spell.id, root_spell4_id: @root}

  defp player(guid, health) do
    %{
      guid: guid,
      type: :player,
      faction: 167,
      level: 50,
      alive?: true,
      health: health,
      max_health: 1_000,
      properties: %{102 => 0.0, 112 => 0.5, 154 => 0.25, 158 => 0.0, 162 => 1.0, 163 => 1.0}
    }
  end

  defp fixed_roll(95, 103), do: 100
  defp fixed_roll(1, 10_000), do: 1

  defp run(effect, caster, target, random \\ &fixed_roll/2) do
    targets = [%{unit: target, flags: 2, effects: []}]
    world = %{effect_id: fn -> 1 end, random: random}

    {[%{effects: effects}], actions, []} =
      Caster.run_effect(effect, @spell, caster, {targets, [], []}, world, %{root_spell4_id: @root})

    {effects, actions}
  end

  defp logs(actions) do
    for {:to_all, :server_combat_log, packet} <- actions do
      {:ok, type, reader} = packet |> PacketReader.new() |> PacketReader.read_bits(6)
      {:ok, amount, reader} = PacketReader.read_uint32(reader)
      {:ok, overheal, _reader} = PacketReader.read_uint32(reader)
      {type, amount, overheal}
    end
  end

  test "an extra heal scales with the modified primary roll and uses remaining missing health" do
    caster = Map.put(player(1, 1_000), :pvp_team, 0)

    caster = %{
      caster
      | properties:
          Map.merge(caster.properties, %{102 => 1.0, 127 => 1.5, 162 => 2.0, 166 => 0.25})
    }

    target = Map.put(player(2, 575), :pvp_team, 0)

    # 100 * 1.5 crit * 2 outgoing * 1.25 PvP = 375, then round(375 * 0.5) = 188.
    # Only 50 health is missing by the time the second heal lands.
    assert {[%{damage: %{combat_result: 1, adjusted_damage: 375, overkill_amount: 0}}], actions} =
             run(@heal, caster, target)

    assert logs(actions) == [{13, 50, 138}]
    assert [{:heal, 2, 375}, {:heal, 2, 50}] == Enum.filter(actions, &match?({:heal, _, _}, &1))

    assert [{:heal_threat, 1, 2, 375}, {:heal_threat, 1, 2, 50}] ==
             Enum.filter(actions, &match?({:heal_threat, _, _, _}, &1))

    assert [
             {:dealt_crit, 1, 2, @source},
             {:dealt_heal, 1, 2, @source},
             {:dealt_multi_heal, 1, 2, @source}
           ] ==
             Enum.filter(
               actions,
               &match?(
                 {trigger, _, _, _} when trigger in [:dealt_crit, :dealt_heal, :dealt_multi_heal],
                 &1
               )
             )
  end

  test "a positive but fully overhealing roll logs the extra landing without restoring health or adding threat" do
    assert {[%{damage: %{adjusted_damage: 0, overkill_amount: 100}}], actions} =
             run(@heal, player(1, 1_000), player(2, 1_000))

    assert logs(actions) == [{13, 0, 50}]
    assert {:dealt_heal, 1, 2, @source} in actions
    assert {:dealt_multi_heal, 1, 2, @source} in actions
    refute Enum.any?(actions, &match?({:heal, _, _}, &1))
    refute Enum.any?(actions, &match?({:heal_threat, _, _, _}, &1))
  end

  test "a missed roll or an extra heal that rounds to zero produces no extra event or log" do
    caster = player(1, 1_000)
    target = player(2, 700)

    miss = fn
      95, 103 -> 100
      1, 10_000 -> 10_000
    end

    for {healer, roll} <- [{caster, miss}, {put_in(caster.properties[112], 0.001), &fixed_roll/2}] do
      assert {[%{damage: %{adjusted_damage: 100, overkill_amount: 0}}], actions} =
               run(@heal, healer, target, roll)

      assert logs(actions) == []
      assert {:dealt_heal, 1, 2, @source} in actions
      refute Enum.any?(actions, &match?({:dealt_multi_heal, _, _, _}, &1))
    end
  end

  test "periodic, shield, and non-player heals preserve their primary result without Multi-Heal" do
    caster = player(1, 1_000)
    target = Map.merge(player(2, 700), %{shield: 20, max_shield: 150})

    tick = %{
      effect_unique_id: 1,
      periodic: %{
        kind: :heal,
        effect: Map.put(@heal, :tickTime, 1_000),
        spell4: @spell,
        caster: caster
      }
    }

    periodic_actions = Caster.periodic_tick(tick, target, random: &fixed_roll/2)
    {_, shield_actions} = run(@shield, caster, target)
    assert {:heal, 2, 100} in periodic_actions
    assert {:heal_shield, 2, 100} in shield_actions

    for actions <- [periodic_actions, shield_actions] do
      assert [{12, _, _}] = logs(actions)
      refute Enum.any?(actions, &match?({:dealt_multi_heal, _, _, _}, &1))
    end

    for {healer, receiver} <- [{caster, %{target | type: :creature}}, {%{caster | type: :creature}, target}] do
      assert {[%{damage: %{adjusted_damage: 100, overkill_amount: 0}}], actions} =
               run(@heal, healer, receiver)

      assert logs(actions) == []
      refute Enum.any?(actions, &match?({:dealt_multi_heal, _, _, _}, &1))
    end
  end
end
