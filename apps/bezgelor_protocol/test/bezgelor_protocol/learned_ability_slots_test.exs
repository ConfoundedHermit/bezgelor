defmodule BezgelorProtocol.LearnedAbilitySlotsTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.AbilityPackets
  alias BezgelorProtocol.Handler.CastSpellHandler
  alias BezgelorProtocol.Packets.World.ServerItemAdd

  @character %{id: 7}

  test "learned grants fill holes in slot order before appending" do
    assert {[10, 30, 20, 40], [30, 40], packets} =
             AbilityPackets.grant_abilities(@character, [10, nil, 20], [20, 30, 30, 40])

    assert [
             {:server_item_add, _} = first,
             {:server_spell_update, _},
             {:server_item_add, _} = second,
             {:server_spell_update, _}
           ] = packets

    assert first == item_at(30, 1)
    assert second == item_at(40, 3)
  end

  test "only grants with learned slots get packets when the learned range is full" do
    limit = AbilityPackets.mount_slot_base()
    occupied = Enum.to_list(1..(limit - 1))
    base = 1_000

    assert {filled, [^base], [item, {:server_spell_update, _}]} =
             AbilityPackets.grant_abilities(@character, occupied, [base, base + 1])

    assert filled == occupied ++ [base]
    assert item == item_at(base, limit - 1)
    assert {^filled, [], []} = AbilityPackets.grant_abilities(@character, filled, [base + 1])

    retired = AbilityPackets.drop_abilities(filled, [base])
    assert {^retired, [], []} = AbilityPackets.grant_abilities(@character, retired, [base + 1])

    assert {^filled, [^base], [^item, {:server_spell_update, _}]} =
             AbilityPackets.grant_abilities(@character, retired, [base + 1, base])
  end

  test "only the spell that vacated a slot can make a cast from that slot valid again" do
    slots = AbilityPackets.drop_abilities([10, 30, 20], [30])
    assert slots == [10, {:vacant, 30}, 20]
    assert AbilityPackets.present(slots) == [10, 20]

    assert {swapped, [40], [added, {:server_spell_update, _}]} =
             AbilityPackets.grant_abilities(@character, slots, [40])

    assert added == item_at(40, 3)
    assert CastSpellHandler.ability_at(%{abilities: swapped}, 1) == nil
    assert CastSpellHandler.ability_at(%{abilities: swapped}, 3) == 40

    assert {[10, 30, 20, 40], [30], [regranted, {:server_spell_update, _}]} =
             AbilityPackets.grant_abilities(@character, swapped, [30])

    assert regranted == item_at(30, 1)
  end

  defp item_at(base, slot) do
    AbilityPackets.encode(%ServerItemAdd{
      guid: 0x7000_0000_0000 + @character.id * 1_000 + slot,
      item_id: base,
      location: :ability,
      bag_index: slot,
      stack_count: 1,
      durability: 0.0
    })
  end
end
