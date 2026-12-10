defmodule BezgelorWorld.Combat.CalmThreatTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @pos {1_000.0, 10.0, 1_000.0}

  for {spell, threat_row} <- [{41_603, 204_695}, {52_462, 204_705}] do
    test "Calm #{spell} reduces only the Medic's existing threat in its area" do
      {zone, world_id} = start_zone()

      [affected, no_medic_threat, outside] =
        for distance <- [3.0, 5.0, 25.0] do
          npc = spawn_creature(world_id, ahead(@pos, 0.0, distance), level: 50, health: 100_000)

          :ok =
            Instance.update_creature(zone, npc, fn c ->
              c
              |> Map.put(:script_flags, %{passive: true, stationary: true})
              |> Map.put(:auto_attack, false)
            end)

          npc
        end

      medic = enter_player(zone, 1, class: 4, level: 50, position: @pos, health: 100_000)
      ally = enter_player(zone, 2, position: @pos, health: 100_000, report: false)

      for npc <- [affected, outside] do
        assert {:ok, :damaged, _} = Instance.damage_creature(zone, npc, medic, 400)
      end

      for npc <- [affected, no_medic_threat, outside] do
        assert {:ok, :damaged, _} = Instance.damage_creature(zone, npc, ally, 350)
      end

      assert creature(zone, affected).ai.threat_table == %{medic => 400, ally => 350}
      assert creature(zone, no_medic_threat).ai.threat_table == %{ally => 350}
      assert creature(zone, outside).ai.threat_table == %{medic => 400, ally => 350}

      cast(zone, medic, {:spell4, unquote(spell)})

      assert_receive {:sent, 1, :server_spell_go, packet}, 3_000

      assert creature(zone, affected).ai.threat_table == %{medic => 300, ally => 350}
      assert creature(zone, no_medic_threat).ai.threat_table == %{ally => 350}
      assert creature(zone, outside).ai.threat_table == %{medic => 400, ally => 350}

      targets =
        for %{unit_id: guid, effects: effects} <- SpellPacketDecode.go(packet).targets,
            Enum.any?(effects, &(&1.spell4_effect_id == unquote(threat_row))),
            into: MapSet.new(),
            do: guid

      assert targets == MapSet.new([affected, no_medic_threat])
    end
  end
end
