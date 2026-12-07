defmodule BezgelorWorld.Quest.SelfAdvancingQuestSpellsTest do
  @moduledoc """
  A quest spell that advances its own quest (QuestAdvanceObjective rows) and that no table gives
  the player is put on the quest tracker for the steps it advances. "Indigenous Mapping" (6963,
  Exile, level 12): objectives 12893, 12863 and 12894 are ActivateEntity with `data` Spell4 36553
  "Release Mapjabbit", whose four QuestAdvanceObjective rows advance steps 0 to 3, each behind an
  InSubZone prerequisite on the caster (2940, 2939, 2941, 2942). Production: 5 holders, no
  completion ever; report 340 ("cannot release the mapjabbits").
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Abilities, QuestLog}
  alias BezgelorWorld.Spell.Caster

  @quest 6963
  @spell 36_553
  # 12893 Verdant Sanctuary, 12863 Puddlejump Pools, 12894 Rushing Glen, 12895 Horizon Plateau
  @objectives [12_893, 12_863, 12_894, 12_895]

  defp log(progress, state \\ 1),
    do: QuestLog.new([%{id: @quest, state: state, flags: 2, objectives: progress, reset: nil}])

  describe "Abilities.wanted/1" do
    test "Release Mapjabbit is the ability of each unfinished step it advances" do
      assert Abilities.wanted(log([0, 0, 0, 0])) == MapSet.new(for o <- @objectives, do: {@spell, o})
    end

    test "a released step drops out; the Horizon Plateau step (data 0) keeps the ability" do
      assert Abilities.wanted(log([1, 1, 1, 0])) == MapSet.new([{@spell, 12_895}])
      assert Abilities.wanted(log([0, 1, 1, 1])) == MapSet.new([{@spell, 12_893}])
    end

    test "nothing once the quest is Achieved, and the cast is allowed only while wanted" do
      assert Abilities.wanted(log([1, 1, 1, 1], 2)) == MapSet.new()
      assert Abilities.allowed?(log([0, 0, 0, 0]), @spell)
      refute Abilities.allowed?(log([1, 1, 1, 1], 2), @spell)
    end
  end

  describe "the cast" do
    defp player(world_zone_id, log) do
      %{
        guid: 0x2000_0001,
        type: :player,
        position: {1.0, 2.0, 3.0},
        rotation: {0.0, 0.0, 0.0},
        world_zone_id: world_zone_id,
        quests: log
      }
    end

    defp cast(unit) do
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: @spell}, unit, 0)
      {:schedule, delay, id} = List.last(actions)
      {_caster, actions} = Caster.execute(caster, id, unit, delay, %{unit: fn _ -> nil end})
      for {:quest_advance_step, _guid, @quest, index, amount} <- actions, do: {index, amount}
    end

    test "released in the Verdant Sanctuary (zone 2940), it advances step 0 only" do
      assert cast(player(2940, log([0, 0, 0, 0]))) == [{0, 1}]
    end

    test "released in Rushing Glen (zone 2941), it advances step 2 only" do
      assert cast(player(2941, log([0, 0, 0, 0]))) == [{2, 1}]
    end

    test "released outside the four places, it is refused without advancing a step" do
      caster = Caster.new()
      unit = player(1675, log([0, 0, 0, 0]))

      assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
               Caster.cast(caster, %{spell4_id: @spell, client_cast_id: 7}, unit, 0)

      {:ok, 7, reader} = PacketReader.read_uint32(PacketReader.new(payload))
      {:ok, @spell, reader} = PacketReader.read_bits(reader, 18)
      assert {:ok, 0x97, _} = PacketReader.read_bits(reader, 9)
    end
  end
end
