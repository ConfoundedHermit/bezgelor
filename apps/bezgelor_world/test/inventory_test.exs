defmodule BezgelorWorld.InventoryTest do
  @moduledoc "NexusForever Inventory logic on the in-memory model (no database)."
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.{
    ServerItemAdd,
    ServerItemDelete,
    ServerItemMove,
    ServerItemStackCountUpdate,
    ServerItemSwap
  }

  alias BezgelorWorld.Handler.ItemMoveHandler
  alias BezgelorWorld.Inventory

  # Real Item2 ids: Tester's starting Warrior gear, another chest piece, a
  # stackable item (max 20) and bags (4 and 6 slots).
  @chest 81359
  @weapon 81346
  @shield 8534
  @other_chest 447
  @stackable 987
  @bag4 4753
  @bag6 4754

  defp stored(id, item_id, container_type, slot, quantity \\ 1) do
    %{
      id: id,
      item_id: item_id,
      container_type: container_type,
      slot: slot,
      quantity: quantity,
      max_stack: 1,
      durability: 100,
      bound: false
    }
  end

  defp tester(extra \\ []) do
    Inventory.new(
      1,
      [
        stored(2, @chest, :equipped, 0),
        stored(5, @weapon, :equipped, 16),
        stored(4, @shield, :equipped, 15)
      ] ++ extra
    )
  end

  defp loc(location, bag_index), do: %{location: location, bag_index: bag_index}

  defp move(model, {fl, fi}, {tl, ti}), do: ItemMoveHandler.move(model, loc(fl, fi), loc(tl, ti))

  test "item info follows Item2/Item2Family/ItemSlot" do
    assert %{bag?: true, max_stack: 4, stackable?: false} = Inventory.item_info(@bag4)
    assert %{stackable?: true, max_stack: 20} = Inventory.item_info(@stackable)
    # ItemSlot 20 (WeaponPrimary) fits EquippedItem 16 only
    assert Inventory.item_info(@weapon).slot_flags == Bitwise.bsl(1, 16)
  end

  describe "ItemMove" do
    test "unequip into an empty inventory slot sends ServerItemMove" do
      assert {:ok, model} = move(tester(), {0, 16}, {1, 3})
      assert model.packets == [%ServerItemMove{guid: 5, location: 1, bag_index: 3}]
      assert [{:place, %{id: 5}, :bag, 3}] = Inventory.changes(model)
      assert Inventory.equipment_changed?(model)
    end

    test "equipping over an equipped item swaps them" do
      model = tester([stored(9, @other_chest, :bag, 3)])
      assert {:ok, model} = move(model, {1, 3}, {0, 0})

      assert model.packets == [
               %ServerItemSwap{
                 to: %{guid: 9, location: 0, bag_index: 0},
                 from: %{guid: 2, location: 1, bag_index: 3}
               }
             ]

      assert Enum.sort(Inventory.changes(model)) ==
               Enum.sort([
                 {:place, stored(9, @other_chest, :bag, 3), :equipped, 0},
                 {:place, stored(2, @chest, :equipped, 0), :bag, 3}
               ])
    end

    test "a bind-on-equip item binds when put on, once (the client stops asking)" do
      alias BezgelorProtocol.Packets.World.ServerItemFlags
      # Item2 1138: a chest piece (type 15, as the tester's) with bind_flags 0x10 (bind on equip).
      model = tester([stored(9, 1138, :bag, 3)])

      assert {:ok, model} = move(model, {1, 3}, {0, 0})
      assert %ServerItemFlags{guid: 9, flags: 0x01} in model.packets
      assert Enum.any?(Inventory.changes(model), &match?({:attrs, %{id: 9}, %{bound: true}}, &1))

      # Off and on again: already bound, nothing more to tell.
      assert {:ok, model} = move(model, {0, 0}, {1, 5})
      assert {:ok, model} = move(model, {1, 5}, {0, 0})
      assert Enum.count(model.packets, &match?(%ServerItemFlags{}, &1)) == 1

      # Bind on pickup gear (the tester's, bind_flags 0x08) is not bound by equipping.
      model = tester([stored(10, @other_chest, :bag, 3)])
      assert {:ok, model} = move(model, {1, 3}, {0, 0})
      refute Enum.any?(model.packets, &match?(%ServerItemFlags{}, &1))
    end

    test "moving within the inventory doesn't touch equipment" do
      model = tester([stored(9, @other_chest, :bag, 3)])
      assert {:ok, model} = move(model, {1, 3}, {1, 7})
      assert model.packets == [%ServerItemMove{guid: 9, location: 1, bag_index: 7}]
      refute Inventory.equipment_changed?(model)
    end

    test "invalid destinations send ServerItemError with the item guid" do
      model = tester([stored(9, @other_chest, :bag, 3), stored(10, @stackable, :bag, 4, 5)])

      # a chest in the weapon slot, a stackable in the chest slot
      assert {:error, %{item_guid: 9, error_code: :item_not_valid_for_slot}} =
               move(model, {1, 3}, {0, 16})

      assert {:error, %{item_guid: 10, error_code: :item_not_valid_for_slot}} =
               move(model, {1, 4}, {0, 0})

      # past the 16 inventory slots, and an unknown location
      assert {:error, %{error_code: :item_not_valid_for_slot}} = move(model, {1, 3}, {1, 16})
      assert {:error, %{error_code: :item_not_valid_for_slot}} = move(model, {1, 3}, {9, 0})
    end

    test "a swap may not put the displaced item in a slot it doesn't fit" do
      model = tester([stored(10, @stackable, :bag, 4, 5)])
      # dragging the weapon onto the stack would put the stack in the weapon slot
      assert {:error, %{item_guid: 5, error_code: :item_not_valid_for_slot}} =
               move(model, {0, 16}, {1, 4})
    end

    test "missing source item is ignored" do
      assert {:ignore, _} = move(tester(), {1, 0}, {1, 1})
    end

    test "moving a stack to its own slot does not merge it with itself" do
      model = tester([stored(10, @stackable, :bag, 0, 5)])
      assert {:ok, ^model} = move(model, {1, 0}, {1, 0})
    end

    test "stacks merge, deleting the emptied stack" do
      model = tester([stored(10, @stackable, :bag, 0, 5), stored(11, @stackable, :bag, 1, 7)])
      assert {:ok, model} = move(model, {1, 0}, {1, 1})

      assert model.packets == [
               %ServerItemStackCountUpdate{guid: 11, stack_count: 12},
               %ServerItemDelete{guid: 10, reason: :loot}
             ]

      assert Enum.sort(Inventory.changes(model)) ==
               Enum.sort([
                 {:check_stack, stored(10, @stackable, :bag, 0, 5)},
                 {:check_stack, stored(11, @stackable, :bag, 1, 7)},
                 {:delete, stored(10, @stackable, :bag, 0, 5)},
                 {:quantity, stored(11, @stackable, :bag, 1, 7), 12}
               ])
    end

    test "stacks merge up to the max stack, leaving the rest" do
      model = tester([stored(10, @stackable, :bag, 0, 15), stored(11, @stackable, :bag, 1, 18)])
      assert {:ok, model} = move(model, {1, 0}, {1, 1})

      assert model.packets == [
               %ServerItemStackCountUpdate{guid: 11, stack_count: 20},
               %ServerItemStackCountUpdate{guid: 10, stack_count: 13}
             ]

      assert Enum.sort(Inventory.changes(model)) ==
               Enum.sort([
                 {:check_stack, stored(10, @stackable, :bag, 0, 15)},
                 {:check_stack, stored(11, @stackable, :bag, 1, 18)},
                 {:quantity, stored(10, @stackable, :bag, 0, 15), 13},
                 {:quantity, stored(11, @stackable, :bag, 1, 18), 20}
               ])
    end

    test "a full inventory still allows swaps" do
      full = for i <- 0..15, do: stored(100 + i, @other_chest, :bag, i)
      assert {:ok, model} = move(tester(full), {1, 0}, {0, 0})
      assert [%ServerItemSwap{}] = model.packets
    end
  end

  describe "bags" do
    test "equipping a bag grows the inventory" do
      model = tester([stored(20, @bag4, :bag, 0), stored(9, @other_chest, :bag, 2)])
      assert {:error, %{error_code: :item_not_valid_for_slot}} = move(model, {1, 2}, {1, 19})
      assert {:ok, model} = move(model, {1, 0}, {0, 17})

      # Bags bind on equip (Item2 bind_flags 0x10): the client is told it is soulbound.
      assert model.packets == [
               %ServerItemMove{guid: 20, location: 0, bag_index: 17},
               %BezgelorProtocol.Packets.World.ServerItemFlags{guid: 20, flags: 0x01}
             ]

      assert model.bags[1].slots == 20
      assert {:max_stack, _, 4} = List.keyfind(Inventory.changes(model), :max_stack, 0)
      assert {:ok, _} = move(model, {1, 2}, {1, 19})
    end

    test "unequipping a bag needs room for its slots" do
      # 16 + 4 slots; 17 items fill all but 3
      items = for i <- 0..16, do: stored(100 + i, @other_chest, :bag, i)
      model = tester([stored(20, @bag4, :equipped, 17) | items])
      assert model.bags[1].slots == 20

      assert {:error, %{item_guid: 20, error_code: :item_bag_must_be_empty}} =
               move(model, {0, 17}, {1, 18})
    end

    test "unequipping a bag moves items out of the removed slots" do
      model = tester([stored(20, @bag4, :equipped, 17), stored(21, @other_chest, :bag, 18)])
      assert {:ok, model} = move(model, {0, 17}, {1, 5})

      assert model.packets == [
               %ServerItemMove{guid: 21, location: 1, bag_index: 0},
               %ServerItemMove{guid: 20, location: 1, bag_index: 5}
             ]

      assert model.bags[1].slots == 16
    end

    test "swapping an equipped bag for a bigger one resizes by the difference" do
      model = tester([stored(20, @bag4, :equipped, 17), stored(22, @bag6, :bag, 3)])
      assert {:ok, model} = move(model, {1, 3}, {0, 17})
      assert model.bags[1].slots == 22

      assert [
               %ServerItemSwap{to: %{guid: 22, location: 0, bag_index: 17}},
               %BezgelorProtocol.Packets.World.ServerItemFlags{guid: 22, flags: 0x01}
             ] = model.packets

      # and back again, dragging the equipped bag onto the inventory bag
      model = %{model | packets: []}
      assert {:ok, model} = move(model, {0, 17}, {1, 3})
      assert model.bags[1].slots == 20
    end

    test "swapping an equipped bag for a smaller one needs room only for the difference" do
      # 6 slots equipped (22 in all); the 4-slot bag in the inventory takes its place. The 17 items
      # (with the bag) leave 5 free: the displaced 6 slots are not all needed, the 2 lost are.
      items = for i <- 0..16, i != 3, do: stored(100 + i, @other_chest, :bag, i)
      model = tester([stored(20, @bag6, :equipped, 17), stored(22, @bag4, :bag, 3) | items])
      assert model.bags[1].slots == 22

      assert {:ok, model} = move(model, {1, 3}, {0, 17})
      assert model.bags[1].slots == 20
    end

    test "swapping an equipped bag for a smaller one is refused when the items would not fit" do
      # 21 items fill the 22 slots: after the 4-slot bag takes the place of the 6, 20 slots remain.
      items = for i <- 0..20, i != 3, do: stored(100 + i, @other_chest, :bag, i)
      model = tester([stored(20, @bag6, :equipped, 17), stored(22, @bag4, :bag, 3) | items])

      # the dragged bag (22) is the item the refusal names
      assert {:error, %{item_guid: 22, error_code: :item_bag_must_be_empty}} =
               move(model, {1, 3}, {0, 17})
    end
  end

  describe "ItemSplit" do
    test "creates a stack and reduces the source" do
      model = tester([stored(10, @stackable, :bag, 0, 12)])
      assert {:ok, model} = Inventory.split(model, 10, {1, 6}, 5)

      assert [{:item_add, ref, :no_reason}, %ServerItemStackCountUpdate{guid: 10, stack_count: 7}] =
               model.packets

      assert [
               {:check_stack, %{id: 10, quantity: 12}},
               {:quantity, _, 7},
               {:insert, %{slot: 6, quantity: 5, item_id: @stackable}}
             ] = Inventory.changes(model)

      assert {:new, _} = ref
    end

    test "rejects invalid splits like NexusForever" do
      model = tester([stored(10, @stackable, :bag, 0, 12), stored(11, @stackable, :bag, 1, 3)])
      assert {:error, :count} = Inventory.split(model, 10, {1, 6}, 12)
      assert {:error, :occupied} = Inventory.split(model, 10, {1, 1}, 2)
      assert {:error, :not_stackable} = Inventory.split(model, 2, {1, 6}, 1)
      assert {:error, :no_item} = Inventory.split(model, 999, {1, 6}, 1)
      assert {:error, :bad_location} = Inventory.split(model, 10, {1, 16}, 1)
    end
  end

  describe "ItemDelete" do
    test "deletes with reason Loot" do
      assert {:ok, model} = Inventory.delete(tester(), {0, 15})
      assert model.packets == [%ServerItemDelete{guid: 4, reason: :loot}]
      assert [{:delete, %{id: 4}}] = Inventory.changes(model)
      assert Inventory.equipment_changed?(model)
      assert {:error, :no_item} = Inventory.delete(tester(), {1, 0})
    end
  end

  test "ServerItemAdd packets for split stacks get their database guid on commit" do
    # commit/1 maps {:item_add, ref, reason} to ServerItemAdd.from_db/2
    assert %ServerItemAdd{guid: 77, location: :bag, bag_index: 6, stack_count: 5} =
             ServerItemAdd.from_db(%{
               id: 77,
               item_id: @stackable,
               container_type: :bag,
               slot: 6,
               quantity: 5,
               charges: nil,
               durability: 100
             })
  end
end
